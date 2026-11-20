// Interface lives in teampilot-agent-api; the SSH implementation stays here.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show WorkPlaneScriptRunner;

import 'dart:convert';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../../../../models/ssh_profile.dart';
import '../../../../ssh/ssh_client_factory.dart';
import '../../../../ssh/ssh_run_result.dart';
import '../../../../ssh/ssh_storage_io.dart';

/// Storage-plane SSH exec used by manifest flush and post-flush hooks.
final class SshWorkPlaneScriptRunner implements WorkPlaneScriptRunner {
  const SshWorkPlaneScriptRunner({
    required this.sshClientFactory,
    required this.profile,
  });

  final SshClientFactory sshClientFactory;
  final SshProfile profile;

  /// Returns a runner when [sshProfileId] resolves; otherwise `null` (local FS).
  static SshWorkPlaneScriptRunner? tryCreate({
    required String? sshProfileId,
    required SshClientFactory? sshClientFactory,
    required SshProfile? Function(String profileId)? profileById,
  }) {
    final id = sshProfileId?.trim() ?? '';
    if (id.isEmpty || sshClientFactory == null || profileById == null) {
      return null;
    }
    final profile = profileById(id);
    if (profile == null) return null;
    return SshWorkPlaneScriptRunner(
      sshClientFactory: sshClientFactory,
      profile: profile,
    );
  }

  @override
  Future<void> runScript(
    String script, {
    required String operation,
    Duration? timeout,
  }) {
    return _run(
      command: 'bash -s',
      stdin: utf8.encode(script),
      operation: operation,
      timeout: timeout,
    );
  }

  @override
  Future<void> runStdinCommand({
    required String command,
    required List<int> stdin,
    required String operation,
    Duration? timeout,
  }) {
    return _run(
      command: command,
      stdin: stdin,
      operation: operation,
      timeout: timeout,
    );
  }

  Future<void> _run({
    required String command,
    required List<int> stdin,
    required String operation,
    Duration? timeout,
  }) async {
    final result = await sshClientFactory.runOnStorageWithStdin(
      profile,
      command,
      stdin: stdin,
      timeout: timeout ?? SshStorageIo.provisionPhaseTimeout,
    );
    if (sshRunFailed(result)) {
      final detail = sshRunOutputDetail(result);
      throw StateError('$operation failed on ${profile.host}: $detail');
    }
  }
}
