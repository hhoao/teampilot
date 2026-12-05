import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Minimal local filesystem for package tests that need real SQLite/files.
class LocalFilesystem implements AgentWritableFileSystem {
  LocalFilesystem({p.Context? pathContext})
    : pathContext = pathContext ?? p.context;

  final p.Context pathContext;

  @override
  PathAddressing get addressing => pathContext.style == p.Style.windows
      ? PathAddressing.windows
      : PathAddressing.posix;

  @override
  bool get isRemote => false;

  @override
  Future<AgentFileStat> stat(String path) async {
    final value = await FileStat.stat(path);
    return switch (value.type) {
      FileSystemEntityType.directory => const _Stat.directory(),
      FileSystemEntityType.file => _Stat.file(value.size, value.modified),
      FileSystemEntityType.link => const _Stat.notFound(),
      _ => const _Stat.notFound(),
    };
  }

  @override
  Future<void> ensureDir(String path) =>
      Directory(path).create(recursive: true);

  @override
  Future<void> removeRecursive(String path) async {
    final entity = FileSystemEntity.typeSync(path, followLinks: false);
    switch (entity) {
      case FileSystemEntityType.directory:
        await Directory(path).delete(recursive: true);
      case FileSystemEntityType.file:
        await File(path).delete();
      case FileSystemEntityType.link:
        await Link(path).delete();
      default:
        break;
    }
  }

  @override
  Future<void> rename(String from, String to) async {
    await ensureDir(pathContext.dirname(to));
    await File(from).rename(to);
  }

  @override
  Future<String?> readString(String path) async {
    try {
      return await File(path).readAsString();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<List<int>?> readBytes(String path) async {
    try {
      return await File(path).readAsBytes();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length) async {
    final file = File(path);
    if (!await file.exists()) return null;
    final raf = await file.open();
    try {
      await raf.setPosition(offset);
      return await raf.read(length);
    } finally {
      await raf.close();
    }
  }

  @override
  Future<void> writeString(String path, String content) async {
    await ensureDir(pathContext.dirname(path));
    await File(path).writeAsString(content);
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    await ensureDir(pathContext.dirname(path));
    await File(path).writeAsBytes(bytes);
  }

  @override
  Future<void> atomicWrite(String path, String content) =>
      writeString(path, content);

  @override
  Future<void> appendString(String path, String content) async {
    await ensureDir(pathContext.dirname(path));
    await File(path).writeAsString(content, mode: FileMode.append);
  }

  @override
  Future<void> appendBytes(String path, List<int> bytes) async {
    await ensureDir(pathContext.dirname(path));
    await File(path).writeAsBytes(bytes, mode: FileMode.append);
  }

  @override
  Future<List<AgentDirEntry>> listDir(String path) async {
    final dir = Directory(path);
    if (!await dir.exists()) return const [];
    return [
      await for (final entity in dir.list(followLinks: false))
        _DirEntry(pathContext.basename(entity.path), entity is Directory),
    ];
  }

  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async {
    final dir = Directory(path);
    if (!await dir.exists()) return const [];
    return [
      await for (final entity in dir.list(recursive: true, followLinks: false))
        _DirEntry(
          pathContext.relative(entity.path, from: path),
          entity is Directory,
        ),
    ];
  }

  @override
  Future<void> copyFile(String source, String destination) async {
    await ensureDir(pathContext.dirname(destination));
    await File(source).copy(destination);
  }

  @override
  Future<String> createTempDir({String? prefix, String? parent}) async =>
      (await (parent == null ? Directory.systemTemp : Directory(parent))
              .createTemp(prefix ?? ''))
          .path;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Stat implements AgentFileStat {
  const _Stat._(this.kind, this.size, this.mtime);

  const _Stat.directory() : this._('directory', null, null);
  const _Stat.notFound() : this._('notFound', null, null);
  _Stat.file(int? size, DateTime? mtime) : this._('file', size, mtime);

  final String kind;
  @override
  final int? size;
  @override
  final DateTime? mtime;

  @override
  bool get exists => kind != 'notFound';
  @override
  bool get isFile => kind == 'file';
  @override
  bool get isDirectory => kind == 'directory';
}

class _DirEntry implements AgentDirEntry {
  const _DirEntry(this.name, this.isDirectory);

  @override
  final String name;
  @override
  final bool isDirectory;
}
