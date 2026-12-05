import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../acp.dart';

/// One model row from `doubao model list --json`.
class DoubaoModelRecord {
  const DoubaoModelRecord({required this.id, required this.name});

  final String id;
  final String name;
}

/// Parsed `doubao model list` payload. Empty when the CLI is logged out,
/// the command fails, or the payload is not a model list.
class DoubaoModelList {
  const DoubaoModelList({
    this.models = const [],
    this.defaultModel = '',
    this.rememberedEffort = '',
  });

  final List<DoubaoModelRecord> models;
  final String defaultModel;
  final String rememberedEffort;
}

class DoubaoModelListProcessResult {
  const DoubaoModelListProcessResult({
    required this.exitCode,
    required this.stdout,
  });

  final int exitCode;
  final String stdout;
}

typedef DoubaoModelListRunner =
    Future<DoubaoModelListProcessResult> Function(
      String executable,
      List<String> arguments,
    );

const _emptyModelList = DoubaoModelList();

/// Same field names as `parseModelList` in `adapter/doubao-acp.mjs`.
///
/// Official `doubao model list --json` wraps the rows in
/// `result.models` and marks the account default with `is_default`.
/// Ids the command does not return are left out. Nothing is invented.
DoubaoModelList parseDoubaoModelList(Object? payload) {
  if (payload is String) {
    final trimmed = payload.trim();
    if (trimmed.isEmpty) return _emptyModelList;
    try {
      return _fromDecoded(jsonDecode(trimmed));
    } on FormatException {
      for (final line in trimmed.split('\n')) {
        final candidate = line.trim();
        if (!candidate.startsWith('{') && !candidate.startsWith('[')) {
          continue;
        }
        try {
          final parsed = _fromDecoded(jsonDecode(candidate));
          if (parsed.models.isNotEmpty) return parsed;
        } on FormatException {
          continue;
        }
      }
      return _emptyModelList;
    }
  }
  return _fromDecoded(payload);
}

DoubaoModelList _fromDecoded(Object? data) {
  if (data is List) {
    return DoubaoModelList(models: _records(data));
  }
  if (data is! Map) return _emptyModelList;
  if (data['is_error'] == true) return _emptyModelList;
  final result = data['result'];
  final source =
      result is Map &&
          (result['models'] != null ||
              result['modelList'] != null ||
              result['model_list'] != null)
      ? result
      : data;
  var raw = source['models'] ?? source['modelList'] ?? source['model_list'];
  if (raw is Map && raw['item_list'] is List) raw = raw['item_list'];
  if (raw is! List) raw = const [];
  return DoubaoModelList(
    models: _records(raw),
    defaultModel: _defaultModel(source, data, raw),
    rememberedEffort: _firstText([
      source['rememberedEffort'],
      source['remembered_effort'],
      data['rememberedEffort'],
      data['remembered_effort'],
    ]),
  );
}

String _defaultModel(
  Map<dynamic, dynamic> source,
  Map<dynamic, dynamic> data,
  List<dynamic> raw,
) {
  final named = _firstText([
    source['defaultModel'],
    source['default_model'],
    data['defaultModel'],
    data['default_model'],
  ]);
  if (named.isNotEmpty) return named;
  for (final item in raw) {
    if (item is! Map || item['is_default'] != true) continue;
    final id = _text(
      item['value'] ?? item['id'] ?? item['model_id'] ?? item['modelId'],
    );
    if (id.isNotEmpty) return id;
  }
  return '';
}

String _firstText(List<Object?> values) {
  for (final value in values) {
    final text = _text(value);
    if (text.isNotEmpty) return text;
  }
  return '';
}

List<DoubaoModelRecord> _records(List<dynamic> items) {
  final seen = <String>{};
  final models = <DoubaoModelRecord>[];
  for (final item in items) {
    final record = _record(item);
    if (record == null || !seen.add(record.id)) continue;
    models.add(record);
  }
  return models;
}

DoubaoModelRecord? _record(Object? item) {
  if (item is String) {
    final value = item.trim();
    if (value.isEmpty) return null;
    return DoubaoModelRecord(id: value, name: value);
  }
  if (item is! Map) return null;
  final value = _text(
    item['value'] ?? item['id'] ?? item['model_id'] ?? item['modelId'],
  );
  if (value.isEmpty) return null;
  final name = _text(
    item['name'] ??
        item['label'] ??
        item['display_name'] ??
        item['displayName'],
  );
  return DoubaoModelRecord(id: value, name: name.isEmpty ? value : name);
}

String _text(Object? value) => value?.toString().trim() ?? '';

class _CacheEntry {
  const _CacheEntry({
    required this.fetchedAt,
    required this.models,
    required this.defaultModel,
  });

  final DateTime fetchedAt;
  final List<DoubaoModelRecord> models;
  final String defaultModel;
}

class _CatalogUpdates extends ChangeNotifier {
  void bump() => notifyListeners();
}

/// In-memory `doubao model list --json` cache for the compose picker.
///
/// A non-empty result is reused for [cacheTtl]. An empty or failed result is
/// not stored, so the next open runs the command again. [updates] fires when
/// a fetch starts and when it finishes, so an open menu can show a spinner
/// before any model id exists.
class DoubaoModelCatalog {
  DoubaoModelCatalog({
    DoubaoModelListRunner? runner,
    this.cacheTtl = const Duration(minutes: 2),
    DateTime Function()? clock,
  }) : _runner = runner ?? _runModelListProcess,
       _clock = clock ?? DateTime.now;

  /// Host registry injected by the app descriptor. When set, the model list
  /// starts the shared service through it so Resource Manager can show it.
  static TerminalResourceHost? terminalResources;

  final DoubaoModelListRunner _runner;
  final Duration cacheTtl;
  final DateTime Function() _clock;
  final _updates = _CatalogUpdates();
  final Map<String, _CacheEntry> _memory = {};
  final Map<String, Future<void>> _inFlight = {};
  final Set<String> _loading = {};

  Listenable get updates => _updates;

  bool isLoading(String providerId) => _loading.contains(_key(providerId));

  List<String> modelIdsFor(String providerId) {
    final models = _memory[_key(providerId)]?.models;
    if (models == null || models.isEmpty) return const [];
    return [for (final model in models) model.id];
  }

  /// Null when the CLI did not give this id a name distinct from the id.
  String? displayNameFor({
    required String providerId,
    required String modelId,
  }) {
    final models = _memory[_key(providerId)]?.models;
    if (models == null) return null;
    for (final model in models) {
      if (model.id != modelId) continue;
      final name = model.name.trim();
      if (name.isEmpty || name == model.id) return null;
      return name;
    }
    return null;
  }

  String defaultModelFor(String providerId) =>
      _memory[_key(providerId)]?.defaultModel.trim() ?? '';

  Future<void> ensureLoaded({
    required String providerId,
    String? executable,
    bool forceRefresh = false,
  }) {
    final key = _key(providerId);
    if (!forceRefresh && _isFresh(_memory[key])) {
      return Future<void>.value();
    }
    final existing = _inFlight[key];
    if (existing != null) return existing;

    _loading.add(key);
    _updates.bump();
    final task = _load(key, executable).whenComplete(() {
      _loading.remove(key);
      _inFlight.remove(key);
      _updates.bump();
    });
    _inFlight[key] = task;
    return task;
  }

  Future<void> _load(String key, String? executable) async {
    final trimmed = executable?.trim() ?? '';
    final bin = trimmed.isEmpty ? 'doubao' : trimmed;
    DoubaoModelListProcessResult result;
    try {
      result = await _runner(bin, const ['model', 'list', '--json']);
    } on Object {
      return;
    }
    if (result.exitCode != 0) return;
    final parsed = parseDoubaoModelList(result.stdout);
    if (parsed.models.isEmpty) return;
    _memory[key] = _CacheEntry(
      fetchedAt: _clock(),
      models: parsed.models,
      defaultModel: parsed.defaultModel,
    );
  }

  bool _isFresh(_CacheEntry? entry) {
    if (entry == null || entry.models.isEmpty) return false;
    final age = _clock().difference(entry.fetchedAt);
    return !age.isNegative && age < cacheTtl;
  }

  String _key(String providerId) => providerId.trim();
}

/// Starts the official background service, then runs [arguments].
///
/// `doubao --service-start` launches `doubao --type=service` and returns.
/// If that service is already up, the command exits non-zero and says so.
/// Either outcome leaves the service running, so the model list can attach.
Future<DoubaoModelListProcessResult> runDoubaoModelList(
  String executable,
  List<String> arguments, {
  required DoubaoModelListRunner start,
}) async {
  try {
    await start(executable, const ['--service-start']);
  } on Object {
    // A starter failure still lets the model list try the existing service.
  }
  return start(executable, arguments);
}

/// Runs `doubao model list --json` and kills the client if it is still going
/// after 8 seconds. The shared Doubao service is left alone: only this
/// process is killed.
Future<DoubaoModelListProcessResult> _runModelListProcess(
  String executable,
  List<String> arguments,
) async {
  final host = DoubaoModelCatalog.terminalResources;
  if (host != null) {
    try {
      await host.ensureStarted(
        doubaoSharedTerminalResource,
        executable: executable,
      );
    } on Object {
      // The model list still tries the existing service below.
    }
    return _startDoubaoProcess(
      executable,
      arguments,
      timeout: const Duration(seconds: 8),
    );
  }
  return runDoubaoModelList(
    executable,
    arguments,
    start: (bin, args) => _startDoubaoProcess(
      bin,
      args,
      timeout: args.isNotEmpty && args.first == '--service-start'
          ? const Duration(seconds: 15)
          : const Duration(seconds: 8),
    ),
  );
}

Future<DoubaoModelListProcessResult> _startDoubaoProcess(
  String executable,
  List<String> arguments, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  Process process;
  try {
    process = await Process.start(executable, arguments);
  } on Object {
    return const DoubaoModelListProcessResult(exitCode: -1, stdout: '');
  }
  final stdout = process.stdout.transform(utf8.decoder).join();
  unawaited(process.stderr.drain<void>().then((_) {}, onError: (Object _) {}));
  try {
    final code = await process.exitCode.timeout(timeout);
    return DoubaoModelListProcessResult(exitCode: code, stdout: await stdout);
  } on TimeoutException {
    process.kill();
    unawaited(stdout.then((_) {}, onError: (Object _) {}));
    return const DoubaoModelListProcessResult(exitCode: -1, stdout: '');
  } on Object {
    process.kill();
    return const DoubaoModelListProcessResult(exitCode: -1, stdout: '');
  }
}
