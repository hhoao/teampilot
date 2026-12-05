import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:synchronized/synchronized.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import '../io/filesystem.dart';

final class LocalProcessByteTransport implements ByteTransport {
  const LocalProcessByteTransport(this.starter);

  final ProcessStarter starter;

  @override
  Future<ByteChannel> open(SpawnPlan plan) async {
    final process = await starter.start(
      executable: plan.executable,
      arguments: plan.arguments,
      environment: plan.environment,
      workingDirectory: plan.workingDirectory,
    );
    return _ProcessByteChannel(process);
  }
}

final class _ProcessByteChannel
    implements ByteChannel, ProcessBackedByteChannel {
  _ProcessByteChannel(this._process);

  final ProcessIo _process;
  bool _inputClosed = false;
  Future<void>? _closeFuture;

  @override
  Stream<Uint8List> get input => _process.stdout;

  @override
  Stream<Uint8List> get stderr => _process.stderr;

  @override
  Future<int> get exitCode => _process.exitCode;

  @override
  int? get pid => _process.pid;

  @override
  void write(Uint8List data) => _process.write(data);

  @override
  Future<void> closeInput() async {
    if (_inputClosed) return;
    _inputClosed = true;
    await _process.closeInput();
  }

  @override
  Future<void> close() => _closeFuture ??= _process.close();
}

final class FileApplyJournalStore implements ApplyJournalStore {
  FileApplyJournalStore(this.directory);

  final String directory;

  File _file(String key) =>
      File(p.join(directory, '${sha256.convert(utf8.encode(key))}.jsonl'));

  @override
  Future<List<ApplyJournalEntry>> read(String key) async {
    final file = _file(key);
    if (!await file.exists()) return [];
    final entries = <ApplyJournalEntry>[];
    for (final line in await file.readAsLines()) {
      if (line.trim().isEmpty) continue;
      final json = jsonDecode(line);
      if (json is! Map<String, Object?>) {
        throw const FormatException('Invalid apply journal entry');
      }
      entries.add(
        ApplyJournalEntry(
          planDigest: json['planDigest']! as String,
          operationId: json['operationId']! as String,
          completed: json['completed']! as bool,
          path: json['path'] as String?,
          resultSha256: json['sha256'] as String?,
        ),
      );
    }
    return entries;
  }

  @override
  Future<void> append(String key, ApplyJournalEntry entry) async {
    final file = _file(key);
    await file.parent.create(recursive: true);
    await file.writeAsString(
      '${jsonEncode(entry.toJson())}\n',
      mode: FileMode.append,
      flush: true,
    );
  }

  @override
  Future<T> runExclusive<T>(String key, Future<T> Function() action) async {
    final lock = File('${_file(key).path}.lock');
    await lock.parent.create(recursive: true);
    while (true) {
      try {
        await lock.create(exclusive: true);
      } on PathExistsException {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        continue;
      }
      try {
        return await action();
      } finally {
        await lock.delete();
      }
    }
  }
}

/// [ApplyJournalStore] over the plane's own [Filesystem]. A remote home plane
/// (SFTP/WSL) must journal on its target filesystem; the local [FileApplyJournalStore]
/// writes a destination-only path (e.g. the remote `$HOME`) through `dart:io`,
/// which fails on a device whose root is read-only.
final class FilesystemApplyJournalStore implements ApplyJournalStore {
  FilesystemApplyJournalStore(this._fs, this.directory);

  final Filesystem _fs;
  final String directory;

  /// In-process serialization per journal file; remote backends have no shared
  /// OS file lock, and a single app process is the only writer.
  static final _locks = <String, Lock>{};

  String _file(String key) => _fs.pathContext.join(
    directory,
    '${sha256.convert(utf8.encode(key))}.jsonl',
  );

  Lock _lockFor(String path) => _locks.putIfAbsent(path, Lock.new);

  @override
  Future<List<ApplyJournalEntry>> read(String key) async {
    final content = await _fs.readString(_file(key));
    if (content == null || content.isEmpty) return const [];
    final entries = <ApplyJournalEntry>[];
    for (final line in const LineSplitter().convert(content)) {
      if (line.trim().isEmpty) continue;
      final json = jsonDecode(line);
      if (json is! Map<String, Object?>) {
        throw const FormatException('Invalid apply journal entry');
      }
      entries.add(
        ApplyJournalEntry(
          planDigest: json['planDigest']! as String,
          operationId: json['operationId']! as String,
          completed: json['completed']! as bool,
          path: json['path'] as String?,
          resultSha256: json['sha256'] as String?,
        ),
      );
    }
    return entries;
  }

  @override
  Future<void> append(String key, ApplyJournalEntry entry) async {
    await _fs.ensureDir(directory);
    await _fs.appendBytes(
      _file(key),
      utf8.encode('${jsonEncode(entry.toJson())}\n'),
    );
  }

  @override
  Future<T> runExclusive<T>(String key, Future<T> Function() action) =>
      _lockFor(_file(key)).synchronized(action);
}
