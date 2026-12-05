import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import '../io/filesystem.dart';

/// Host byte-storage adapter; production runtime assembly remains out of scope.
final class FileEventStorageAdapter implements EventStorage {
  FileEventStorageAdapter(this.filesystem);

  final Filesystem filesystem;

  @override
  Future<void> appendBytes(String path, List<int> bytes) =>
      filesystem.appendBytes(path, bytes);

  @override
  Future<Uint8List?> readRange(String path, int start, int length) async {
    if (start < 0 || length < 0) {
      throw RangeError.value(start < 0 ? start : length, 'byte range');
    }
    final bytes = await filesystem.readBytesRange(path, start, length);
    return bytes == null ? null : Uint8List.fromList(bytes);
  }

  @override
  Future<void> truncate(String path, int length) async {
    if (length < 0) throw RangeError.value(length, 'length');
    final stat = await filesystem.stat(path);
    if (!stat.exists) {
      return;
    }
    if (!stat.isFile) {
      throw StateError('Event storage path is not a file: $path');
    }
    if (length > (stat.size ?? 0)) {
      throw RangeError.value(length, 'length');
    }
    final bytes = await filesystem.readBytesRange(path, 0, length);
    await filesystem.writeBytes(path, bytes ?? const <int>[]);
  }

  @override
  Future<EventStorageStat> stat(String path) async {
    final stat = await filesystem.stat(path);
    return EventStorageStat(
      exists: stat.exists,
      isFile: stat.isFile,
      isDirectory: stat.isDirectory,
      size: stat.size ?? 0,
    );
  }

  @override
  Future<void> ensureDirectory(String path) => filesystem.ensureDir(path);

  @override
  Future<List<EventStorageEntry>> list(String path) async {
    final entries = await filesystem.listDir(path);
    return [
      for (final entry in entries)
        EventStorageEntry(
          path: filesystem.pathContext.join(path, entry.name),
          stat: await stat(filesystem.pathContext.join(path, entry.name)),
        ),
    ];
  }
}
