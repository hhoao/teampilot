import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

/// Process-local byte storage for tests and in-memory runtime compositions.
final class MemoryEventStorage implements EventStorage {
  MemoryEventStorage({p.Context? pathContext})
    : _path = pathContext ?? p.context;

  final p.Context _path;
  final Map<String, Uint8List> _files = {};
  final Set<String> _directories = {};

  @override
  Future<void> appendBytes(String path, List<int> bytes) async {
    final normalized = _normalize(path);
    await ensureDirectory(_path.dirname(normalized));
    final current = _files[normalized];
    if (current == null) {
      _files[normalized] = Uint8List.fromList(bytes);
      return;
    }
    final appended = Uint8List(current.length + bytes.length)
      ..setRange(0, current.length, current)
      ..setRange(current.length, current.length + bytes.length, bytes);
    _files[normalized] = appended;
  }

  @override
  Future<Uint8List?> readRange(String path, int start, int length) async {
    _checkRange(start, length);
    final bytes = _files[_normalize(path)];
    if (bytes == null) return null;
    if (start >= bytes.length || length == 0) return Uint8List(0);
    final end = start + length < bytes.length ? start + length : bytes.length;
    return Uint8List.fromList(bytes.sublist(start, end));
  }

  @override
  Future<void> truncate(String path, int length) async {
    _checkRange(0, length);
    final normalized = _normalize(path);
    final bytes = _files[normalized];
    if (bytes == null) {
      if (_directories.contains(normalized)) {
        throw StateError('Event storage path is a directory: $path');
      }
      return;
    }
    if (length > bytes.length) {
      throw RangeError.value(length, 'length');
    }
    _files[normalized] = Uint8List.fromList(bytes.sublist(0, length));
  }

  @override
  Future<EventStorageStat> stat(String path) async {
    final normalized = _normalize(path);
    final bytes = _files[normalized];
    if (bytes != null) {
      return EventStorageStat(
        exists: true,
        isFile: true,
        isDirectory: false,
        size: bytes.length,
      );
    }
    if (_directories.contains(normalized)) {
      return const EventStorageStat(
        exists: true,
        isFile: false,
        isDirectory: true,
      );
    }
    return const EventStorageStat(
      exists: false,
      isFile: false,
      isDirectory: false,
    );
  }

  @override
  Future<void> ensureDirectory(String path) async {
    final normalized = _normalize(path);
    if (_files.containsKey(normalized)) {
      throw StateError('Event storage path is a file: $path');
    }
    var current = normalized;
    while (!_directories.contains(current)) {
      if (_files.containsKey(current)) {
        throw StateError('Event storage parent is a file: $current');
      }
      _directories.add(current);
      final parent = _path.dirname(current);
      if (parent == current) break;
      current = parent;
    }
  }

  @override
  Future<List<EventStorageEntry>> list(String path) async {
    final normalized = _normalize(path);
    final stat = await this.stat(normalized);
    if (!stat.exists || !stat.isDirectory) return const [];
    final children = <String>{
      for (final file in _files.keys)
        if (_path.dirname(file) == normalized) file,
      for (final directory in _directories)
        if (_path.dirname(directory) == normalized) directory,
    }.toList()..sort();
    return [
      for (final child in children)
        EventStorageEntry(path: child, stat: await this.stat(child)),
    ];
  }

  String _normalize(String path) => _path.normalize(path);
}

void _checkRange(int start, int length) {
  if (start < 0 || length < 0) {
    throw RangeError.value(start < 0 ? start : length, 'byte range');
  }
}
