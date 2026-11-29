import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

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
    final root = await fileSystem.canonicalPath(options.root);
    if (p.normalize(p.absolute(options.root)) != request.rootIdentity ||
        await fileSystem.canonicalPath(request.plan.workRoot) != root) {
      throw const PlanApplyException(
        'ApplyPlan root identity mismatch',
        code: 'root_mismatch',
      );
    }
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
    plan: PlanCanonicalCodec.decode(jsonEncode(rawPlan)),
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

final class IoFileSystem implements AgentWritableFileSystem {
  @override
  Future<AgentFileStat> stat(String path) async {
    final type = await FileSystemEntity.type(path, followLinks: true);
    return _IoFileStat(
      exists: type != FileSystemEntityType.notFound,
      isFile: type == FileSystemEntityType.file,
      isDirectory: type == FileSystemEntityType.directory,
    );
  }

  @override
  Future<Uint8List> readBytes(String path) => File(path).readAsBytes();

  @override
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
      if (canonical != p.normalize(p.absolute(path))) {
        throw FileSystemException('Write target is not canonical', path);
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
  Future<void> remove(String path, {required bool recursive}) async {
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
  Future<bool> createLink({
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
        await copyTree(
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
  Future<String?> readLink(String path) async {
    if (await FileSystemEntity.type(path, followLinks: false) !=
        FileSystemEntityType.link) {
      return null;
    }
    return Link(path).target();
  }
}

final class _IoFileStat implements AgentFileStat {
  const _IoFileStat({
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
