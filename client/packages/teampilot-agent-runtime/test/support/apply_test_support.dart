import 'dart:async';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

PlanBlob planBlob(List<int> bytes) => PlanBlob.fromBytes(bytes);

ApplyPlan applyPlan({
  required String root,
  required List<ConfigOperation> operations,
  Iterable<PlanBlob> blobs = const [],
  Iterable<ConfigPrecondition> preconditions = const [],
  PlanPathStyle pathStyle = PlanPathStyle.posix,
  int protocolVersion = applyPlanProtocolVersion,
}) => ApplyPlan(
  workRoot: root,
  pathStyle: pathStyle,
  operations: operations,
  blobs: blobs,
  preconditions: preconditions,
  protocolVersion: protocolVersion,
);

final class MemoryFileSystem implements AgentWritableFileSystem {
  MemoryFileSystem({
    String root = '/work',
    PlanPathStyle pathStyle = PlanPathStyle.posix,
  }) : context = p.Context(
         style: pathStyle == PlanPathStyle.windows
             ? p.Style.windows
             : p.Style.posix,
       ) {
    directories.add(context.normalize(root));
  }

  final p.Context context;
  final Map<String, Uint8List> files = <String, Uint8List>{};
  final directories = <String>{};
  final links = <String, String>{};
  final writes = <String>[];
  final removals = <String>[];
  Object? writeError;

  /// When false, [createLink] reports an unsupported backend so plans fall
  /// back to [copyTree].
  bool linkSupported = true;

  @override
  Future<AgentFileStat> stat(String path) async {
    final canonical = await canonicalPath(path);
    return MemoryFileStat(
      exists:
          files.containsKey(canonical) ||
          directories.contains(canonical) ||
          links.containsKey(canonical),
      isFile: files.containsKey(canonical),
      isDirectory:
          directories.contains(canonical) ||
          (links.containsKey(canonical) &&
              directories.contains(await canonicalPath(links[canonical]!))),
    );
  }

  @override
  Future<Uint8List> readBytes(String path) async {
    final canonical = await canonicalPath(path);
    final bytes = files[canonical];
    if (bytes == null) throw StateError('Missing file: $path');
    return Uint8List.fromList(bytes);
  }

  @override
  Future<String> canonicalPath(String path) async {
    final normalized = context.normalize(path);
    final parts = context.split(normalized);
    final resolved = <String>[
      if (context.isAbsolute(normalized) && context.style == p.Style.posix)
        context.separator,
    ];
    for (final part in parts) {
      if (part.isEmpty || part == context.separator) continue;
      resolved.add(part);
      final candidate = context.joinAll(resolved);
      final target = links[candidate];
      if (target != null) {
        final absoluteTarget = context.normalize(
          context.isAbsolute(target)
              ? target
              : context.join(context.dirname(candidate), target),
        );
        resolved
          ..clear()
          ..addAll(context.split(absoluteTarget));
      }
    }
    final joined = context.joinAll(resolved);
    return context.isAbsolute(normalized) && !context.isAbsolute(joined)
        ? context.join(context.separator, joined)
        : joined;
  }

  @override
  Future<void> atomicWriteBytes(
    String path,
    List<int> bytes, {
    int? mode,
  }) async {
    writes.add(path);
    final error = writeError;
    if (error != null) throw error;
    final canonical = await canonicalPath(path);
    if (links.containsKey(canonical)) {
      throw StateError('Atomic write followed a symlink');
    }
    files[canonical] = Uint8List.fromList(bytes);
  }

  @override
  Future<void> ensureDir(String path) async {
    directories.add(await canonicalPath(path));
  }

  @override
  Future<void> remove(String path, {required bool recursive}) async {
    removals.add(path);
    final canonical = await canonicalPath(path);
    files.remove(canonical);
    directories.remove(canonical);
    links.remove(canonical);
    if (recursive) {
      final prefix = '$canonical/';
      files.removeWhere((key, _) => key.startsWith(prefix));
      directories.removeWhere((key) => key.startsWith(prefix));
      links.removeWhere((key, _) => key.startsWith(prefix));
    }
  }

  @override
  Future<void> rename(String source, String destination) async {
    final from = await canonicalPath(source);
    final to = await canonicalPath(destination);
    final bytes = files.remove(from);
    if (bytes != null) files[to] = bytes;
    if (directories.remove(from)) directories.add(to);
    final link = links.remove(from);
    if (link != null) links[to] = link;
  }

  @override
  Future<bool> createLink({
    required String target,
    required String linkPath,
  }) async {
    if (!linkSupported) return false;
    links[await canonicalPath(linkPath)] = context.normalize(target);
    return true;
  }

  @override
  Future<void> copyTree({
    required String source,
    required String destination,
    List<String> excludedSegments = const [],
  }) async {
    final from = await canonicalPath(source);
    final to = await canonicalPath(destination);
    final prefix = '$from/';
    String? relative(String path) {
      if (!path.startsWith(prefix)) return null;
      final value = path.substring(prefix.length);
      return excludedSegments.any(context.split(value).contains) ? null : value;
    }

    final copiedFiles = {
      for (final entry in files.entries)
        if (relative(entry.key) case final rel?) rel: entry.value,
    };
    final copiedDirs = {
      for (final dir in directories)
        if (relative(dir) case final rel?) rel,
    };
    final copiedLinks = {
      for (final entry in links.entries)
        if (relative(entry.key) case final rel?) rel: entry.value,
    };
    directories.add(to);
    for (final entry in copiedFiles.entries) {
      files[context.join(to, entry.key)] = Uint8List.fromList(entry.value);
    }
    for (final dir in copiedDirs) {
      directories.add(context.join(to, dir));
    }
    for (final entry in copiedLinks.entries) {
      links[context.join(to, entry.key)] = entry.value;
    }
  }

  @override
  Future<String?> readLink(String path) async => links[context.normalize(path)];
}

final class MemoryFileStat implements AgentFileStat {
  const MemoryFileStat({
    required this.exists,
    required this.isFile,
    required this.isDirectory,
  });

  @override
  final bool exists;
  @override
  final bool isFile;
  @override
  final bool isDirectory;
}

final class MemoryJournalStore implements ApplyJournalStore {
  MemoryJournalStore({this.failOnAppend = false});

  final entries = <String, List<ApplyJournalEntry>>{};
  final keys = <String>[];
  final _tails = <String, Future<void>>{};
  bool failOnAppend;

  @override
  Future<List<ApplyJournalEntry>> read(String key) async =>
      List.unmodifiable(entries[key] ?? const []);

  @override
  Future<void> append(String key, ApplyJournalEntry entry) async {
    if (failOnAppend) throw StateError('Journal append failed');
    keys.add(key);
    entries.putIfAbsent(key, () => []).add(entry);
  }

  @override
  Future<T> runExclusive<T>(String key, Future<T> Function() action) {
    final previous = _tails[key] ?? Future<void>.value();
    final gate = Completer<void>();
    final queued = previous.then((_) => gate.future);
    _tails[key] = queued;
    return previous.then((_) async {
      try {
        return await action();
      } finally {
        gate.complete();
        if (identical(_tails[key], queued)) {
          _tails.remove(key);
        }
      }
    });
  }
}

final class RecordingStepRunner implements ArtifactStepRunner {
  RecordingStepRunner({this.onRun});

  final calls =
      <({String stepId, String key, Map<String, String> environment})>[];
  final Future<void> Function()? onRun;

  @override
  Future<void> run({
    required String stepId,
    required String idempotencyKey,
    required Map<String, String> arguments,
    required Map<String, String> environment,
  }) async {
    calls.add((stepId: stepId, key: idempotencyKey, environment: environment));
    await onRun?.call();
  }
}
