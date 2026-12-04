import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';

const helperProtocolVersion = 1;

Future<void> main(List<String> arguments) async {
  try {
    if (arguments.length == 1 && arguments.single == '--version') {
      stdout.writeln('teampilot-apply-plan-helper $helperProtocolVersion');
      return;
    }
    final options = _parseArguments(arguments);
    final request = _decodeRequest(await utf8.decoder.bind(stdin).join());
    if (request.protocolVersion != helperProtocolVersion) {
      throw const PlanApplyException(
        'Unsupported helper protocol version',
        code: 'unsupported_version',
      );
    }
    if (request.digest != request.plan.digest) {
      throw const PlanApplyException(
        'Request digest does not match ApplyPlan',
        code: 'digest_mismatch',
      );
    }
    final fileSystem = IoFileSystem();
    final expected = RootedPath.inPlane(
      options.root,
      addressing: fileSystem.addressing,
    );
    if (expected.canonical != request.rootIdentity ||
        !expected.contains(request.plan.workRoot)) {
      throw const PlanApplyException(
        'ApplyPlan root identity mismatch',
        code: 'root_mismatch',
      );
    }
    // Bound every write to the provisioned root. Resolved once, because the
    // root may sit under a symlinked ancestor and each target is checked in
    // its resolved form.
    fileSystem.writeRoot = await fileSystem.canonicalPath(options.root);
    final result = await LocalPlanApplier(
      fileSystem: fileSystem,
      codec: const DartConfigFormatCodec(),
      stepRunner: const UnsupportedArtifactStepRunner(),
      journal: FileApplyJournalStore(options.journal),
      namespace: 'remote-helper',
    ).apply(request.plan);
    stdout.writeln(jsonEncode(result.toJson()));
    if (result.status == ApplyStatus.needsRecovery) {
      exitCode = 2;
    }
  } on PlanApplyException catch (error) {
    _writeFailure(error.code, error.message);
  } on Object catch (error) {
    _writeFailure('helper_failed', '$error');
  }
}

({String root, String journal}) _parseArguments(List<String> arguments) {
  String? root;
  String? journal;
  for (var index = 0; index < arguments.length; index += 2) {
    if (index + 1 == arguments.length) {
      throw const FormatException('Every helper option requires a value');
    }
    switch (arguments[index]) {
      case '--root':
        root = arguments[index + 1];
      case '--journal':
        journal = arguments[index + 1];
      default:
        throw FormatException('Unknown helper option: ${arguments[index]}');
    }
  }
  if (root == null || root.isEmpty || journal == null || journal.isEmpty) {
    throw const FormatException('Helper requires --root and --journal');
  }
  return (root: p.normalize(p.absolute(root)), journal: journal);
}

_HelperRequest _decodeRequest(String source) {
  final json = jsonDecode(source);
  if (json is! Map<String, Object?>) {
    throw const FormatException('Helper request must be an object');
  }
  final rawPlan = json['plan'];
  if (rawPlan is! Map<String, Object?>) {
    throw const FormatException('Helper request requires a plan object');
  }
  return _HelperRequest(
    protocolVersion: json['protocolVersion'] as int,
    digest: json['digest'] as String,
    rootIdentity: json['rootIdentity'] as String,
    plan: PlanCanonicalCodec.decode(
      jsonEncode(rawPlan),
      addressing: Platform.isWindows
          ? PathAddressing.windows
          : PathAddressing.posix,
    ),
  );
}

void _writeFailure(String code, String message) {
  stdout.writeln(
    jsonEncode({
      'status': 'failed',
      'diagnostics': [
        {'code': code, 'message': message, 'severity': 'error'},
      ],
    }),
  );
  exitCode = 1;
}

final class _HelperRequest {
  const _HelperRequest({
    required this.protocolVersion,
    required this.digest,
    required this.rootIdentity,
    required this.plan,
  });

  final int protocolVersion;
  final String digest;
  final String rootIdentity;
  final ApplyPlan plan;
}

final class IoFileSystem
    implements AgentWritableFileSystem, AgentBytesAtomicWriter {
  IoFileSystem({p.Context? pathContext})
    : pathContext = pathContext ?? p.context;

  /// Explicit context so the helper can be exercised with a foreign-plane
  /// layout in tests; production runs against the context of [addressing].
  final p.Context pathContext;

  /// Canonical form of the work root this process was launched for. When set,
  /// every write must resolve inside it. A write target can still be spelled
  /// through a symlinked ancestor (macOS `/var` → `/private/var`), so the check
  /// resolves the target instead of demanding the raw path be canonical.
  /// Unset for in-process callers, which are protected by the plan sandbox.
  String? writeRoot;

  @override
  PathAddressing get addressing =>
      Platform.isWindows ? PathAddressing.windows : PathAddressing.posix;

  @override
  bool get isRemote => false;

  @override
  Future<AgentFileStat> stat(String path) async {
    final type = await FileSystemEntity.type(path, followLinks: true);
    final exists = type != FileSystemEntityType.notFound;
    final isFile = type == FileSystemEntityType.file;
    final stat = isFile ? await File(path).stat() : null;
    return _IoFileStat(
      exists: exists,
      isFile: isFile,
      isDirectory: type == FileSystemEntityType.directory,
      size: stat?.size,
      mtime: stat?.modified,
    );
  }

  @override
  Future<String?> readString(String path) async {
    final file = File(path);
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  @override
  Future<List<int>?> readBytes(String path) async {
    final file = File(path);
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length) async {
    final file = File(path);
    if (!await file.exists()) return null;
    if (offset < 0) throw ArgumentError.value(offset, 'offset');
    if (length < 0) throw ArgumentError.value(length, 'length');
    final handle = await file.open();
    try {
      await handle.setPosition(offset);
      return await handle.read(length);
    } finally {
      await handle.close();
    }
  }

  @override
  Future<List<AgentDirEntry>> listDir(String path) async {
    final directory = Directory(path);
    if (!await directory.exists()) return const [];
    return [
      await for (final entity in directory.list(followLinks: false))
        _IoDirEntry(
          name: p.basename(entity.path),
          isDirectory: entity is Directory,
        ),
    ];
  }

  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async {
    final directory = Directory(path);
    if (!await directory.exists()) return const [];
    return [
      await for (final entity in directory.list(
        recursive: true,
        followLinks: false,
      ))
        _IoDirEntry(
          name: p.relative(entity.path, from: path),
          isDirectory: entity is Directory,
        ),
    ];
  }

  @override
  Future<void> writeString(String path, String content) async {
    await ensureDir(p.dirname(path));
    await File(path).writeAsString(content, flush: true);
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    await ensureDir(p.dirname(path));
    await File(path).writeAsBytes(bytes, flush: true);
  }

  @override
  Future<void> appendString(String path, String content) async {
    await ensureDir(p.dirname(path));
    await File(path).writeAsString(content, mode: FileMode.append);
  }

  @override
  Future<void> appendBytes(String path, List<int> bytes) async {
    await ensureDir(p.dirname(path));
    await File(path).writeAsBytes(bytes, mode: FileMode.append);
  }

  @override
  Future<void> atomicWrite(String path, String content) =>
      atomicWriteBytes(path, utf8.encode(content));

  @override
  Future<String?> resolveSymlink(String path) async {
    // Canonical absolute path with *all* symlinks resolved, per the port
    // contract. Resolving only when the leaf is a link leaves a symlinked
    // ancestor unresolved (macOS `/var` -> `/private/var`), which then trips
    // the canonical-write guard below.
    try {
      return await File(path).resolveSymbolicLinks();
    } on FileSystemException {
      return null;
    }
  }

  Future<String> canonicalPath(String path) async {
    final normalized = p.normalize(p.absolute(path));
    var current = normalized;
    final missing = <String>[];
    while (await FileSystemEntity.type(current, followLinks: true) ==
        FileSystemEntityType.notFound) {
      missing.add(p.basename(current));
      final parent = p.dirname(current);
      if (parent == current) {
        throw FileSystemException('Cannot resolve canonical path', path);
      }
      current = parent;
    }
    final canonical = await File(current).resolveSymbolicLinks();
    return missing.fold<String>(
      canonical,
      (path, segment) => p.join(path, segment),
    );
  }

  @override
  Future<void> atomicWriteBytes(
    String path,
    List<int> bytes, {
    int? mode,
  }) async {
    final parent = p.dirname(path);
    final temporary = File(
      p.join(parent, '.${p.basename(path)}.${_randomToken()}.tmp'),
    );
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      if (mode != null) {
        final chmod = await Process.run('chmod', [
          mode.toRadixString(8),
          temporary.path,
        ]);
        if (chmod.exitCode != 0) {
          throw FileSystemException('Unable to set file mode', path);
        }
      }
      final canonical = await canonicalPath(path);
      if (await FileSystemEntity.type(path, followLinks: false) ==
          FileSystemEntityType.link) {
        throw FileSystemException('Refusing to replace a symlink', path);
      }
      final root = writeRoot;
      if (root != null && canonical != root && !p.isWithin(root, canonical)) {
        throw FileSystemException('Write target escapes work root', path);
      }
      await temporary.rename(path);
    } finally {
      if (await temporary.exists()) {
        await temporary.delete();
      }
    }
  }

  @override
  Future<void> ensureDir(String path) =>
      Directory(path).create(recursive: true);

  @override
  Future<void> removeRecursive(String path) =>
      removePath(path, recursive: true);

  Future<void> removePath(String path, {required bool recursive}) async {
    final type = await FileSystemEntity.type(path, followLinks: false);
    switch (type) {
      case FileSystemEntityType.directory:
        await Directory(path).delete(recursive: recursive);
      case FileSystemEntityType.link:
        // Unlink the link itself. File.delete() follows the link: a symlink to
        // a directory throws EISDIR, and a symlink to a file would remove the
        // target file instead of the link.
        await Link(path).delete();
      case FileSystemEntityType.file:
        await File(path).delete();
      case FileSystemEntityType.notFound:
        return;
      default:
        throw FileSystemException('Unsupported filesystem entity', path);
    }
  }

  @override
  Future<void> rename(String source, String destination) async {
    final type = await FileSystemEntity.type(source, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      await Directory(source).rename(destination);
    } else {
      await File(source).rename(destination);
    }
  }

  @override
  Future<bool> createSymlink({
    required String target,
    required String linkPath,
  }) async {
    await Link(linkPath).create(target);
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
    await Directory(destination).create(recursive: true);
    await for (final entity in Directory(
      source,
    ).list(recursive: false, followLinks: false)) {
      if (excludedSegments.contains(p.basename(entity.path))) continue;
      final target = p.join(destination, p.basename(entity.path));
      if (entity is Link) {
        await Link(target).create(await entity.target());
      } else if (entity is Directory) {
        await copyTreeExcluding(
          source: entity.path,
          destination: target,
          excludedSegments: excludedSegments,
        );
      } else if (entity is File) {
        await entity.copy(target);
      }
    }
  }

  @override
  Future<void> copyFile(String source, String destination) async {
    await ensureDir(p.dirname(destination));
    await File(source).copy(destination);
  }

  @override
  Future<String?> readSymlinkTarget(String path) async {
    if (await FileSystemEntity.type(path, followLinks: false) !=
        FileSystemEntityType.link) {
      return null;
    }
    return Link(path).target();
  }

  @override
  Future<String> createTempDir({String? prefix, String? parent}) async {
    final directory = await Directory(
      parent ?? Directory.systemTemp.path,
    ).createTemp(prefix ?? '');
    return directory.path;
  }
}

final class _IoFileStat implements AgentFileStat {
  const _IoFileStat({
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

final class _IoDirEntry implements AgentDirEntry {
  const _IoDirEntry({required this.name, required this.isDirectory});

  @override
  final String name;
  @override
  final bool isDirectory;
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
        throw const FormatException('Invalid journal entry');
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

final class UnsupportedArtifactStepRunner implements ArtifactStepRunner {
  const UnsupportedArtifactStepRunner();

  @override
  Future<void> run({
    required String stepId,
    required String idempotencyKey,
    required Map<String, String> arguments,
    required Map<String, String> environment,
  }) async {
    throw PlanApplyException(
      'Artifact step $stepId is not supported by this host',
      code: 'unsupported_artifact_step',
    );
  }
}

String _randomToken() =>
    DateTime.now().microsecondsSinceEpoch.toRadixString(36) +
    math.Random().nextInt(0x10000).toRadixString(36);
