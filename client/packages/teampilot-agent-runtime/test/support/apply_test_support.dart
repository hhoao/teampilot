import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

PlanBlob planBlob(List<int> bytes) => PlanBlob.fromBytes(bytes);

/// A relative plan path on the POSIX plane, for terse fixtures.
RelativePath rel(String spelled) =>
    RelativePath.parse(spelled, addressing: PathAddressing.posix);

/// An absolute plan path on the POSIX plane, for terse fixtures.
RootedPath rooted(String spelled) =>
    RootedPath.inPlane(spelled, addressing: PathAddressing.posix);

ApplyPlan applyPlan({
  required String root,
  required List<ConfigOperation> operations,
  Iterable<PlanBlob> blobs = const [],
  Iterable<ConfigPrecondition> preconditions = const [],
  int protocolVersion = applyPlanProtocolVersion,
  PathAddressing addressing = PathAddressing.posix,
}) => ApplyPlan(
  workRoot: RootedPath.inPlane(root, addressing: addressing),
  operations: operations,
  blobs: blobs,
  preconditions: preconditions,
  protocolVersion: protocolVersion,
);

final class MemoryFileSystem
    implements AgentWritableFileSystem, AgentBytesAtomicWriter {
  MemoryFileSystem({
    String root = '/work',
    this.addressing = PathAddressing.posix,
  }) : context = p.Context(
         style: addressing == PathAddressing.windows
             ? p.Style.windows
             : p.Style.posix,
       ) {
    directories.add(context.normalize(root));
  }

  @override
  final PathAddressing addressing;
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
  bool get isRemote => false;

  @override
  Future<List<int>?> readBytes(String path) async {
    final canonical = await canonicalPath(path);
    final bytes = files[canonical];
    return bytes == null ? null : Uint8List.fromList(bytes);
  }

  @override
  Future<String?> readString(String path) async {
    final bytes = await readBytes(path);
    return bytes == null ? null : utf8.decode(bytes);
  }

  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length) async {
    final bytes = await readBytes(path);
    if (bytes == null) return null;
    if (offset >= bytes.length) return const <int>[];
    final end = offset + length;
    return bytes.sublist(offset, end > bytes.length ? bytes.length : end);
  }

  @override
  Future<List<AgentDirEntry>> listDir(String path) async {
    final canonical = await canonicalPath(path);
    final entries = <String, bool>{};
    for (final key in [...files.keys, ...directories]) {
      if (context.dirname(key) != canonical) continue;
      entries[context.basename(key)] = directories.contains(key);
    }
    for (final key in links.keys) {
      if (context.dirname(key) != canonical) continue;
      entries[context.basename(key)] = false;
    }
    return [
      for (final entry in entries.entries)
        MemoryDirEntry(name: entry.key, isDirectory: entry.value),
    ];
  }

  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async {
    final canonical = await canonicalPath(path);
    final entries = <String, bool>{};
    for (final key in [...files.keys, ...directories, ...links.keys]) {
      if (key == canonical || !context.isWithin(canonical, key)) continue;
      entries[context.relative(key, from: canonical)] = directories.contains(
        key,
      );
    }
    return [
      for (final entry in entries.entries)
        MemoryDirEntry(name: entry.key, isDirectory: entry.value),
    ];
  }

  @override
  Future<void> writeString(String path, String content) =>
      atomicWrite(path, content);

  @override
  Future<void> writeBytes(String path, List<int> bytes) =>
      atomicWriteBytes(path, bytes);

  @override
  Future<void> appendString(String path, String content) async {
    final existing = await readString(path) ?? '';
    await atomicWrite(path, existing + content);
  }

  @override
  Future<void> appendBytes(String path, List<int> bytes) async {
    final existing = await readBytes(path) ?? const <int>[];
    await atomicWriteBytes(path, [...existing, ...bytes]);
  }

  @override
  Future<void> atomicWrite(String path, String content) =>
      atomicWriteBytes(path, utf8.encode(content));

  @override
  Future<void> removeRecursive(String path) =>
      removePath(path, recursive: true);

  @override
  Future<void> copyFile(String source, String destination) async {
    final bytes = await readBytes(source);
    if (bytes == null) throw StateError('Missing file: $source');
    await atomicWriteBytes(destination, bytes);
  }

  @override
  Future<String?> readSymlinkTarget(String linkPath) async =>
      links[context.normalize(linkPath)];

  /// Resolves a path through *any* link in it, not only a final component:
  /// `canonicalPath` asks this question of the deepest existing ancestor.
  @override
  Future<String?> resolveSymlink(String path) async {
    final normalized = context.normalize(path);
    final canonical = await canonicalPath(normalized);
    return canonical == normalized ? null : canonical;
  }

  @override
  Future<String> createTempDir({String? prefix, String? parent}) async {
    final base = parent ?? context.join(context.rootPrefix('/'), 'tmp');
    final directory = context.join(
      base,
      '${prefix ?? ''}${directories.length}',
    );
    directories.add(directory);
    return directory;
  }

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

  Future<void> removePath(String path, {required bool recursive}) async {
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
  Future<bool> createSymlink({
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
  }) => copyTreeExcluding(source: source, destination: destination);

  Future<void> copyTreeExcluding({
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

  Future<String?> readLink(String path) async => links[context.normalize(path)];
}

final class MemoryFileStat implements AgentFileStat {
  const MemoryFileStat({
    required this.exists,
    required this.isFile,
    required this.isDirectory,
    this.size,
    this.mtime,
  });

  @override
  final bool exists;
  @override
  final bool isFile;
  @override
  final bool isDirectory;
  @override
  final int? size;
  @override
  final DateTime? mtime;
}

final class MemoryDirEntry implements AgentDirEntry {
  const MemoryDirEntry({required this.name, required this.isDirectory});

  @override
  final String name;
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
