import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../capabilities/acp_capability.dart';

/// Answer of one throwaway `initialize` + `session/new` handshake.
final class AcpSessionProbeResult {
  const AcpSessionProbeResult({
    required this.configOptions,
    this.modeIds = const [],
    this.currentModeId,
    this.models = const [],
    this.currentModelId,
  });

  /// Session config options the agent reported, in its own order.
  final List<AcpConfigOptionDescriptor> configOptions;

  /// Mode ids from `modes.availableModes`; empty when the agent reports none.
  final List<String> modeIds;
  final String? currentModeId;

  /// Models from `models.availableModels`, in the agent's order.
  ///
  /// This is the `SessionModelState` channel, separate from a `model` config
  /// option: grok publishes both, and only this one carries the display name,
  /// context window and per-model reasoning levels.
  final List<AcpProbeModel> models;
  final String? currentModelId;
}

/// One entry of `session/new`'s `models.availableModels`.
final class AcpProbeModel {
  const AcpProbeModel({
    required this.id,
    this.name = '',
    this.description = '',
    this.contextWindow,
    this.effortLevels = const [],
  });

  final String id;
  final String name;
  final String description;

  /// `_meta.totalContextTokens` when the agent reports one.
  final int? contextWindow;

  /// Reasoning levels from `_meta.reasoningEfforts`, in the agent's order.
  final List<String> effortLevels;
}

/// Runs the smallest ACP handshake that returns `configOptions`.
///
/// This is the same `initialize` + `session/new` exchange a real launch runs,
/// minus the prompt: no model request is made, so it costs no tokens. The
/// caller supplies argv and environment from the agent package, which keeps
/// every per-agent launch quirk out of this file.
///
/// Returns null when the process cannot start, the agent answers an error
/// (`Authentication required` is the common one), or nothing arrives within
/// [timeout]. Callers treat null as "this agent cannot describe its options".
Future<AcpSessionProbeResult?> runAcpSessionProbe({
  required String executable,
  required List<String> arguments,
  required Map<String, String> environment,
  required String workingDirectory,
  Duration timeout = const Duration(seconds: 20),
  String? authenticateMethodId,
  Map<String, Object?> sessionMeta = const {},
}) async {
  if (Platform.isAndroid || Platform.isIOS) return null;
  Process? process;
  StreamSubscription<String>? lines;
  try {
    process = await Process.start(
      executable,
      arguments,
      environment: environment,
      workingDirectory: workingDirectory,
    );
    process.stderr.drain<void>();

    final pending = <int, Completer<Map<String, Object?>>>{};
    var nextId = 0;

    lines = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (line.trim().isEmpty) return;
          Map<String, Object?>? message;
          try {
            final decoded = jsonDecode(line);
            if (decoded is Map) {
              message = Map<String, Object?>.from(decoded);
            }
          } on FormatException {
            return;
          }
          if (message == null) return;
          // Server-initiated traffic: the probe never prompts or reads files,
          // so answer with the smallest valid result and move on.
          if (message.containsKey('method')) {
            final id = message['id'];
            if (id != null) {
              process?.stdin.writeln(
                jsonEncode({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': _emptyResultFor(message['method']),
                }),
              );
            }
            return;
          }
          final id = message['id'];
          if (id is int) pending.remove(id)?.complete(message);
        });

    Future<Map<String, Object?>> request(Map<String, Object?> payload) {
      final id = ++nextId;
      final completer = Completer<Map<String, Object?>>();
      pending[id] = completer;
      process!.stdin.writeln(jsonEncode({...payload, 'id': id}));
      return completer.future.timeout(timeout);
    }

    final init = await request({
      'jsonrpc': '2.0',
      'method': 'initialize',
      'params': {
        'protocolVersion': 1,
        'clientCapabilities': <String, Object?>{},
        'clientInfo': {'name': 'teampilot-probe', 'version': '1'},
      },
    });
    final initResult = init['result'];
    if (initResult is! Map) return null;

    final authId = authenticateMethodId?.trim() ?? '';
    if (authId.isNotEmpty) {
      final methods = initResult['authMethods'];
      final supported = methods is List &&
          methods.any((m) => m is Map && m['id']?.toString() == authId);
      if (supported) {
        await request({
          'jsonrpc': '2.0',
          'method': 'authenticate',
          'params': {'methodId': authId},
        });
      }
    }

    final opened = await request({
      'jsonrpc': '2.0',
      'method': 'session/new',
      'params': {
        'cwd': workingDirectory,
        'mcpServers': const <Object?>[],
        if (sessionMeta.isNotEmpty) '_meta': sessionMeta,
      },
    });
    final result = opened['result'];
    if (result is! Map) return null;

    final modes = result['modes'];
    final available = modes is Map ? modes['availableModes'] : null;
    final models = result['models'];
    return AcpSessionProbeResult(
      configOptions: parseAcpConfigOptions(result['configOptions']),
      modeIds: [
        if (available is List)
          for (final mode in available)
            if (mode is Map && mode['id']?.toString().trim().isNotEmpty == true)
              mode['id'].toString().trim(),
      ],
      currentModeId: modes is Map ? modes['currentModeId']?.toString() : null,
      models: parseAcpProbeModels(models),
      currentModelId: models is Map
          ? models['currentModelId']?.toString()
          : null,
    );
  } on Object {
    return null;
  } finally {
    await lines?.cancel();
    try {
      await process?.stdin.close();
    } on Object {
      // Already closed by the agent exiting.
    }
    process?.kill();
  }
}

/// Parses an ACP `configOptions` array into descriptors.
///
/// Keeps what the landing menu can render: booleans and selects with at least
/// two choices. Grouped select options are flattened, since the menu is a flat
/// list of submenus. The `model` option is dropped: the compose surface has a
/// dedicated model selector, so an agent row for it would duplicate that chip.
List<AcpConfigOptionDescriptor> parseAcpConfigOptions(Object? raw) {
  if (raw is! List) return const [];
  final options = <AcpConfigOptionDescriptor>[];
  for (final entry in raw) {
    if (entry is! Map) continue;
    final id =
        entry['id']?.toString().trim() ??
        entry['configId']?.toString().trim() ??
        '';
    if (id.isEmpty) continue;
    final name = entry['name']?.toString().trim() ?? '';
    final category = entry['category']?.toString().trim();
    if (category == 'model') continue;
    final type = entry['type']?.toString().trim();
    if (type == 'boolean') {
      final current = entry['currentValue'];
      options.add(
        AcpConfigOptionDescriptor(
          id: id,
          name: name.isEmpty ? id : name,
          category: category,
          isBoolean: true,
          currentBoolean: current is bool ? current : null,
        ),
      );
      continue;
    }
    final choices = _parseChoices(entry['options']);
    if (choices.length < 2) continue;
    options.add(
      AcpConfigOptionDescriptor(
        id: id,
        name: name.isEmpty ? id : name,
        category: category,
        isBoolean: false,
        currentValue: entry['currentValue']?.toString(),
        choices: choices,
      ),
    );
  }
  return List<AcpConfigOptionDescriptor>.unmodifiable(options);
}

/// Parses `session/new`'s `models` (`SessionModelState`) into probe models.
///
/// Keeps the metadata the pickers show: display name, description, the
/// `_meta.totalContextTokens` window and `_meta.reasoningEfforts` levels. An
/// entry without a `modelId` is dropped; duplicates keep their first position.
List<AcpProbeModel> parseAcpProbeModels(Object? raw) {
  final available = raw is Map ? raw['availableModels'] : null;
  if (available is! List) return const [];
  final models = <AcpProbeModel>[];
  final seen = <String>{};
  for (final entry in available) {
    if (entry is! Map) continue;
    final id = entry['modelId']?.toString().trim() ?? '';
    if (id.isEmpty || !seen.add(id)) continue;
    final meta = entry['_meta'];
    final window = meta is Map
        ? _positiveInt(meta['totalContextTokens'])
        : null;
    models.add(
      AcpProbeModel(
        id: id,
        name: entry['name']?.toString().trim() ?? '',
        description: entry['description']?.toString().trim() ?? '',
        contextWindow: window,
        effortLevels: _parseEffortLevels(meta is Map ? meta['reasoningEfforts'] : null),
      ),
    );
  }
  return List<AcpProbeModel>.unmodifiable(models);
}

List<String> _parseEffortLevels(Object? raw) {
  if (raw is! List) return const [];
  final levels = <String>[];
  for (final entry in raw) {
    if (entry is! Map) continue;
    final value = entry['value']?.toString().trim() ?? '';
    if (value.isEmpty || levels.contains(value)) continue;
    levels.add(value);
  }
  return List<String>.unmodifiable(levels);
}

int? _positiveInt(Object? raw) {
  final value = switch (raw) {
    int() => raw,
    num() => raw.toInt(),
    String() => int.tryParse(raw.trim()),
    _ => null,
  };
  return value != null && value > 0 ? value : null;
}

List<AcpConfigChoiceDescriptor> _parseChoices(Object? raw) {
  if (raw is! List) return const [];
  final choices = <AcpConfigChoiceDescriptor>[];
  void add(Map entry) {
    final value = entry['value']?.toString().trim() ?? '';
    if (value.isEmpty) return;
    final name = entry['name']?.toString().trim() ?? '';
    final description = entry['description']?.toString().trim() ?? '';
    choices.add(
      AcpConfigChoiceDescriptor(
        value: value,
        name: name.isEmpty ? value : name,
        description: description.isEmpty ? null : description,
      ),
    );
  }

  for (final entry in raw) {
    if (entry is! Map) continue;
    // ACP groups a long select into `{groupId, name, options: [...]}`.
    final nested = entry['options'];
    if (nested is List) {
      for (final option in nested) {
        if (option is Map) add(option);
      }
    } else {
      add(entry);
    }
  }
  return List<AcpConfigChoiceDescriptor>.unmodifiable(choices);
}

Map<String, Object?> _emptyResultFor(Object? method) => switch (method) {
  'fs/read_text_file' => const {'content': ''},
  'session/request_permission' => const {
    'outcome': {'outcome': 'cancelled'},
  },
  _ => const <String, Object?>{},
};
