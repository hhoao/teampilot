import 'dart:convert';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Tiny posix filesystem for Doubao package tests.
final class MemoryFs implements AgentWritableFileSystem {
  final Map<String, String> files = {};
  final Set<String> directories = {};

  @override
  PathAddressing get addressing => PathAddressing.posix;

  @override
  bool get isRemote => false;

  @override
  Future<AgentFileStat> stat(String path) async {
    if (files.containsKey(path)) {
      return _Stat.file(files[path]!.length);
    }
    if (directories.contains(path)) return const _Stat.directory();
    return const _Stat.missing();
  }

  @override
  Future<String?> readString(String path) async => files[path];

  @override
  Future<List<int>?> readBytes(String path) async {
    final text = files[path];
    return text == null ? null : utf8.encode(text);
  }

  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length) async {
    final bytes = await readBytes(path);
    if (bytes == null) return null;
    if (offset >= bytes.length) return const [];
    final end = offset + length;
    return bytes.sublist(offset, end > bytes.length ? bytes.length : end);
  }

  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];

  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async => const [];

  @override
  Future<void> ensureDir(String path) async {
    directories.add(path);
  }

  @override
  Future<void> atomicWrite(String path, String content) async {
    files[path] = content;
  }

  @override
  Future<void> removeRecursive(String path) async {
    files.removeWhere((key, _) => key == path || key.startsWith('$path/'));
    directories.removeWhere((key) => key == path || key.startsWith('$path/'));
  }

  @override
  Future<void> rename(String from, String to) async {
    final text = files.remove(from);
    if (text != null) files[to] = text;
  }

  @override
  Future<void> writeString(String path, String content) async {
    files[path] = content;
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    files[path] = utf8.decode(bytes);
  }

  @override
  Future<void> appendBytes(String path, List<int> bytes) async {
    files[path] = (files[path] ?? '') + utf8.decode(bytes);
  }

  @override
  Future<void> appendString(String path, String content) async {
    files[path] = (files[path] ?? '') + content;
  }

  @override
  Future<bool> createSymlink({
    required String target,
    required String linkPath,
  }) async => false;

  @override
  Future<String?> readSymlinkTarget(String linkPath) async => null;

  @override
  Future<String?> resolveSymlink(String path) async => path;

  @override
  Future<void> copyTree({
    required String source,
    required String destination,
  }) async {}

  @override
  Future<void> copyFile(String source, String destination) async {
    final text = files[source];
    if (text != null) files[destination] = text;
  }

  @override
  Future<String> createTempDir({String? prefix, String? parent}) async {
    final path = '${parent ?? '/tmp'}/${prefix ?? 'tmp'}';
    directories.add(path);
    return path;
  }
}

final class _Stat implements AgentFileStat {
  const _Stat._(this.exists, this.isFile, this.isDirectory, this.size);

  const _Stat.missing() : this._(false, false, false, null);
  const _Stat.directory() : this._(true, false, true, null);
  _Stat.file(int size) : this._(true, true, false, size);

  @override
  final bool exists;
  @override
  final bool isFile;
  @override
  final bool isDirectory;
  @override
  final int? size;
  @override
  DateTime? get mtime => null;
}
