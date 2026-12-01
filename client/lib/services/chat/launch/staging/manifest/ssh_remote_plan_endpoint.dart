import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import '../../../../ssh/ssh_client_factory.dart';

const remotePlanHelperProtocolVersion = 1;

abstract interface class SshRemotePlanTransport {
  Future<SshRemotePlanCommandResult> run(String command, {List<int>? stdin});
  Future<bool> exists(String path);
  Future<void> writeBytes(String path, Uint8List bytes);
}

final class SshRemotePlanCommandResult {
  const SshRemotePlanCommandResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
}

final class SshClientRemotePlanTransport implements SshRemotePlanTransport {
  SshClientRemotePlanTransport({
    required SshClientFactory clientFactory,
    required this.profile,
  }) : _clientFactory = clientFactory;

  final SshClientFactory _clientFactory;
  final SshProfile profile;

  @override
  Future<SshRemotePlanCommandResult> run(
    String command, {
    List<int>? stdin,
  }) async {
    final result = stdin == null
        ? await _clientFactory.runOnStorage(profile, command)
        : await _clientFactory.runOnStorageWithStdin(
            profile,
            command,
            stdin: stdin,
          );
    return SshRemotePlanCommandResult(
      exitCode: result.exitCode ?? -1,
      stdout: utf8.decode(result.stdout, allowMalformed: true),
      stderr: utf8.decode(result.stderr, allowMalformed: true),
    );
  }

  @override
  Future<bool> exists(String path) async {
    final result = await _clientFactory.runOnStorage(
      profile,
      'test -f ${_quote(path)}',
    );
    return result.exitCode == 0;
  }

  @override
  Future<void> writeBytes(String path, Uint8List bytes) async {
    final storage = await _clientFactory.storageFor(profile);
    await storage.writeBytes(path, bytes);
  }
}

final class ApplyPlanHelperBundle {
  const ApplyPlanHelperBundle({
    required this.linuxX64,
    required this.linuxArm64,
    required this.linuxArm,
  });

  final Uint8List linuxX64;
  final Uint8List linuxArm64;
  final Uint8List linuxArm;
}

final class SshRemotePlanEndpoint implements RemotePlanEndpoint {
  SshRemotePlanEndpoint({
    required SshRemotePlanTransport transport,
    required ApplyPlanHelperBundle helper,
  }) : _transport = transport,
       _helper = helper;

  final SshRemotePlanTransport _transport;
  final ApplyPlanHelperBundle _helper;
  String? _cacheDirectory;
  String? _helperPath;

  @override
  Future<ApplyResult> execute({
    required String payload,
    required String rootIdentity,
  }) async {
    // This endpoint only ever serves an SSH remote helper, which always runs on
    // a POSIX plane, so the payload's paths are decoded on POSIX. Addressing is
    // never inferred from the shape of a string.
    final plan = PlanCanonicalCodec.decode(
      payload,
      addressing: PathAddressing.posix,
    );
    final cache = await _ensureHelper();
    final root = p.posix.normalize(rootIdentity);
    final journal = p.posix.join(
      cache,
      'journals',
      sha256.convert(utf8.encode(root)).toString(),
    );
    final prepared = await _transport.run(
      'mkdir -p ${_quote(root)} ${_quote(journal)}',
    );
    _requireSuccess(prepared, 'prepare remote apply');
    final request = jsonEncode({
      'protocolVersion': remotePlanHelperProtocolVersion,
      'digest': plan.digest,
      'rootIdentity': root,
      'plan': jsonDecode(payload),
    });
    final result = await _transport.run(
      '${_quote(_helperPath!)} --root ${_quote(root)} --journal ${_quote(journal)}',
      stdin: utf8.encode(request),
    );
    if (result.exitCode != 0 && result.exitCode != 2) {
      throw StateError(
        'Remote apply helper failed (${result.exitCode}): '
        '${result.stdout.trim()} ${result.stderr.trim()}',
      );
    }
    final decoded = _decodeResult(result);
    if (decoded.status == ApplyStatus.completed && result.exitCode != 0) {
      throw StateError('remote apply helper failed: ${result.stderr.trim()}');
    }
    return decoded;
  }

  Future<String> _ensureHelper() async {
    final cachedDirectory = _cacheDirectory;
    if (cachedDirectory != null && _helperPath != null) return cachedDirectory;
    final architecture = await _detectArchitecture();
    final bytes = switch (architecture) {
      'x86_64' => _helper.linuxX64,
      'aarch64' || 'arm64' => _helper.linuxArm64,
      'armv7l' || 'armv8l' || 'arm' => _helper.linuxArm,
      _ => throw UnsupportedError(
        'Unsupported remote helper architecture: $architecture',
      ),
    };
    final digest = sha256.convert(bytes).toString();
    final home = await _detectHome();
    final cache = p.posix.join(
      home,
      '.teampilot',
      'agent-runtime',
      'apply-plan',
    );
    final helperPath = p.posix.join(
      cache,
      'apply-plan-helper-v$remotePlanHelperProtocolVersion-$digest',
    );
    final prepared = await _transport.run('mkdir -p ${_quote(cache)}');
    _requireSuccess(prepared, 'prepare remote helper cache');
    if (!await _transport.exists(helperPath)) {
      final temporary = '$helperPath.${DateTime.now().microsecondsSinceEpoch}';
      await _transport.writeBytes(temporary, bytes);
      final installed = await _transport.run(
        'chmod 700 ${_quote(temporary)} && mv -f ${_quote(temporary)} ${_quote(helperPath)}',
      );
      _requireSuccess(installed, 'install remote apply helper');
    }
    final version = await _transport.run('${_quote(helperPath)} --version');
    _requireSuccess(version, 'query remote apply helper version');
    if (version.stdout.trim() !=
        'teampilot-apply-plan-helper $remotePlanHelperProtocolVersion') {
      throw StateError('Remote apply helper version mismatch');
    }
    _cacheDirectory = cache;
    _helperPath = helperPath;
    return cache;
  }

  Future<String> _detectArchitecture() async {
    final result = await _transport.run('uname -m');
    _requireSuccess(result, 'detect remote architecture');
    return result.stdout.trim();
  }

  Future<String> _detectHome() async {
    final result = await _transport.run(r'printf %s "$HOME"');
    _requireSuccess(result, 'detect remote home');
    final home = result.stdout.trim();
    if (!p.posix.isAbsolute(home)) {
      throw StateError('Remote HOME is not absolute');
    }
    return p.posix.normalize(home);
  }

  ApplyResult _decodeResult(SshRemotePlanCommandResult result) {
    final lines = result.stdout
        .split('\n')
        .where((line) => line.trim().isNotEmpty);
    if (lines.isEmpty) {
      throw StateError(
        'Remote apply helper returned no result: ${result.stderr.trim()}',
      );
    }
    try {
      return ApplyResult.fromJson(
        jsonDecode(lines.last) as Map<String, Object?>,
      );
    } on Object catch (error) {
      throw StateError(
        'Invalid remote apply helper result: $error; ${result.stderr.trim()}',
      );
    }
  }

  void _requireSuccess(SshRemotePlanCommandResult result, String operation) {
    if (result.exitCode != 0) {
      throw StateError(
        '$operation failed (${result.exitCode}): ${result.stderr.trim()}',
      );
    }
  }
}

String _quote(String value) => "'${value.replaceAll("'", "'\\''")}'";
