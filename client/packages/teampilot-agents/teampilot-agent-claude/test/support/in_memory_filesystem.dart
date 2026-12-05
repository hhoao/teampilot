import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// In-memory implementation of the agent filesystem port for package tests.
class InMemoryFilesystem implements AgentWritableFileSystem {
  InMemoryFilesystem({p.Context? pathContext})
    : pathContext = pathContext ?? p.Context(style: p.Style.posix);

  final p.Context pathContext;

  @override
  PathAddressing get addressing => pathContext.style == p.Style.windows
      ? PathAddressing.windows
      : PathAddressing.posix;

  final Map<String, String> files = {};
  final Map<String, List<int>> byteFiles = {};
  final Set<String> directories = {};
  final Map<String, String> symlinks = {};
  final Map<String, DateTime> mtimes = {};

  String _follow(String path) {
    var current = path;
    while (true) {
      final parent = pathContext.dirname(current);
      if (parent == current || parent.isEmpty) return path;
      final target = symlinks[parent];
      if (target != null) {
        final rel = pathContext.relative(path, from: parent);
        return rel == '.' ? target : pathContext.join(target, rel);
      }
      current = parent;
    }
  }

  @override
  bool get isRemote => false;

  @override
  Future<AgentFileStat> stat(String path) async {
    Future<AgentFileStat> direct(String value) async {
      if (byteFiles.containsKey(value)) {
        return _Stat.file(size: byteFiles[value]!.length, mtime: mtimes[value]);
      }
      if (files.containsKey(value)) {
        return _Stat.file(size: files[value]!.length, mtime: mtimes[value]);
      }
      if (directories.contains(value)) return const _Stat.directory();
      if (symlinks.containsKey(value)) return const _Stat.notFound();
      return const _Stat.notFound();
    }

    final own = await direct(path);
    if (own.exists) return own;
    final followed = _follow(path);
    return followed != path ? direct(followed) : own;
  }

  @override
  Future<void> ensureDir(String path) async {
    var current = pathContext.rootPrefix(path);
    for (final part in pathContext.split(path)) {
      if (part == current || part.isEmpty) continue;
      current = current.isEmpty ? part : pathContext.join(current, part);
      directories.add(current);
    }
    directories.add(path);
  }

  @override
  Future<void> removeRecursive(String path) async {
    bool contains(String key) => key == path || pathContext.isWithin(path, key);
    byteFiles.removeWhere((key, _) => contains(key));
    files.removeWhere((key, _) => contains(key));
    directories.removeWhere(contains);
    symlinks.removeWhere((key, _) => contains(key));
  }

  @override
  Future<void> rename(String from, String to) async {
    final fromStat = await stat(from);
    if (!fromStat.exists) return;
    await ensureDir(pathContext.dirname(to));
    if (fromStat.isDirectory) {
      directories.add(to);
      directories.remove(from);
      for (final dir in directories.toList()) {
        if (pathContext.isWithin(from, dir) && dir != from) {
          directories.remove(dir);
          directories.add(
            pathContext.join(to, pathContext.relative(dir, from: from)),
          );
        }
      }
      for (final key in files.keys.toList()) {
        if (pathContext.isWithin(from, key)) {
          files[pathContext.join(to, pathContext.relative(key, from: from))] =
              files.remove(key)!;
        }
      }
      for (final key in byteFiles.keys.toList()) {
        if (pathContext.isWithin(from, key)) {
          byteFiles[pathContext.join(
            to,
            pathContext.relative(key, from: from),
          )] = byteFiles.remove(
            key,
          )!;
        }
      }
      for (final key in symlinks.keys.toList()) {
        if (pathContext.isWithin(from, key)) {
          symlinks[pathContext.join(
            to,
            pathContext.relative(key, from: from),
          )] = symlinks.remove(
            key,
          )!;
        }
      }
      return;
    }
    final content = files.remove(from);
    if (content != null) {
      files[to] = content;
      return;
    }
    final bytes = byteFiles.remove(from);
    if (bytes != null) {
      byteFiles[to] = bytes;
      return;
    }
    final linkTarget = symlinks.remove(from);
    if (linkTarget != null) symlinks[to] = linkTarget;
  }

  @override
  Future<String?> readString(String path) async {
    final direct = files[path];
    if (direct != null) return direct;
    final bytes = byteFiles[path];
    if (bytes != null) return utf8.decode(bytes);
    final followed = _follow(path);
    if (followed == path) return null;
    final followedText = files[followed];
    if (followedText != null) return followedText;
    final followedBytes = byteFiles[followed];
    return followedBytes != null ? utf8.decode(followedBytes) : null;
  }

  @override
  Future<List<int>?> readBytes(String path) async {
    final bytes = byteFiles[path];
    if (bytes != null) return bytes;
    final text = files[path];
    if (text != null) return text.codeUnits;
    final followed = _follow(path);
    if (followed == path) return null;
    final followedBytes = byteFiles[followed];
    if (followedBytes != null) return followedBytes;
    final followedText = files[followed];
    return followedText?.codeUnits;
  }

  @override
  Future<void> writeString(String path, String content) async {
    await ensureDir(pathContext.dirname(path));
    byteFiles.remove(path);
    files[path] = content;
    mtimes[path] = DateTime.now();
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    await ensureDir(pathContext.dirname(path));
    files.remove(path);
    byteFiles[path] = List<int>.from(bytes);
    mtimes[path] = DateTime.now();
  }

  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length) async {
    final all = await readBytes(path);
    if (all == null) return null;
    if (offset < 0) throw ArgumentError.value(offset, 'offset');
    if (length < 0) throw ArgumentError.value(length, 'length');
    if (offset >= all.length) return <int>[];
    final end = offset + length;
    return all.sublist(offset, end > all.length ? all.length : end);
  }

  @override
  Future<void> appendBytes(String path, List<int> bytes) async {
    final existing = await readBytes(path) ?? <int>[];
    await writeBytes(path, [...existing, ...bytes]);
  }

  @override
  Future<void> atomicWrite(String path, String content) =>
      writeString(path, content);

  @override
  Future<List<AgentDirEntry>> listDir(String path) async {
    if (symlinks.containsKey(path)) return listDir(symlinks[path]!);
    final followed = _follow(path);
    final listPath = followed != path ? followed : path;
    final names = <String, bool>{};
    for (final dir in directories) {
      if (pathContext.dirname(dir) == listPath) {
        names[pathContext.basename(dir)] = true;
      }
    }
    for (final file in files.keys) {
      if (pathContext.dirname(file) == listPath) {
        names[pathContext.basename(file)] = false;
      }
    }
    for (final file in byteFiles.keys) {
      if (pathContext.dirname(file) == listPath) {
        names[pathContext.basename(file)] = false;
      }
    }
    for (final link in symlinks.keys) {
      if (pathContext.dirname(link) == listPath) {
        names[pathContext.basename(link)] = false;
      }
    }
    return [
      for (final entry in names.entries)
        _DirEntry(name: entry.key, isDirectory: entry.value),
    ];
  }

  @override
  Future<bool> createSymlink({
    required String target,
    required String linkPath,
  }) async {
    await ensureDir(pathContext.dirname(linkPath));
    symlinks[linkPath] = target;
    return true;
  }

  @override
  Future<String?> readSymlinkTarget(String linkPath) async =>
      symlinks[linkPath];

  @override
  Future<String?> resolveSymlink(String path) async => symlinks[path] ?? path;

  @override
  Future<void> copyTree({
    required String source,
    required String destination,
  }) async {
    await ensureDir(destination);
    for (final entry in files.entries.toList()) {
      if (pathContext.isWithin(source, entry.key)) {
        files[pathContext.join(
              destination,
              pathContext.relative(entry.key, from: source),
            )] =
            entry.value;
      }
    }
  }

  @override
  Future<void> copyFile(String source, String destination) async {
    final text = files[source];
    final bytes = byteFiles[source];
    await ensureDir(pathContext.dirname(destination));
    if (text != null) {
      files[destination] = text;
    } else if (bytes != null) {
      byteFiles[destination] = bytes;
    }
  }

  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async {
    final entries = <String, bool>{};
    for (final key in files.keys) {
      if (key == path || pathContext.isWithin(path, key)) {
        entries[pathContext.relative(key, from: path)] = false;
      }
    }
    for (final key in byteFiles.keys) {
      if (key == path || pathContext.isWithin(path, key)) {
        entries[pathContext.relative(key, from: path)] = false;
      }
    }
    for (final key in directories) {
      if (key != path && pathContext.isWithin(path, key)) {
        entries[pathContext.relative(key, from: path)] = true;
      }
    }
    return [
      for (final entry in entries.entries)
        _DirEntry(name: entry.key, isDirectory: entry.value),
    ];
  }

  static int _tmpDirCounter = 0;

  @override
  Future<String> createTempDir({String? prefix, String? parent}) async {
    final base = parent ?? '/tmp';
    final name =
        '${prefix ?? ''}${DateTime.now().microsecondsSinceEpoch}_${_tmpDirCounter++}';
    final fullPath = pathContext.join(base, name);
    directories.add(fullPath);
    return fullPath;
  }

  @override
  Future<void> appendString(String path, String content) async {
    final existing = files[path];
    files[path] = (existing ?? '') + content;
    byteFiles.remove(path);
  }
}

final class _Stat implements AgentFileStat {
  const _Stat._(
    this.exists,
    this.isFile,
    this.isDirectory,
    this.size,
    this.mtime,
  );

  const _Stat.notFound() : this._(false, false, false, null, null);
  const _Stat.directory() : this._(true, false, true, null, null);
  _Stat.file({required int size, DateTime? mtime})
    : this._(true, true, false, size, mtime ?? DateTime.utc(2026));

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

final class _DirEntry implements AgentDirEntry {
  const _DirEntry({required this.name, required this.isDirectory});

  @override
  final String name;
  @override
  final bool isDirectory;
}
