import 'package:teampilot/services/cli/remote_cli_locator.dart';
import 'package:teampilot_common/agent_id.dart';
import 'dart:convert';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../utils/logging/logger.dart';
import '../ssh/ssh_client_factory.dart';
import '../ssh/ssh_storage_io.dart';
import 'registry/cli_tool_registry.dart';

export 'package:teampilot_agent_api/teampilot_agent_api.dart' show SshCommandResult, SshCommandRunner, CliExecutableCapability;
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show DefaultRemoteCliLocator;

/// Resolves the absolute path of a CLI on a remote work machine (P3c). Per-target
/// manual override wins; otherwise the CLI's [CliExecutableCapability] probes
/// over the injected [SshCommandRunner]. Generalizes the former
/// flashskyai-only `RemoteFlashskyaiCliLocator` across all 5 CLIs.
class RemoteCliLocator {
  RemoteCliLocator({CliToolRegistry? registry})
    : _registry = registry ?? CliToolRegistry.builtIn();

  final CliToolRegistry _registry;

  Future<String?> resolve({
    required AgentIdentityRef cli,
    required SshCommandRunner run,
    String manualPathOverride = '',
  }) async {
    final manual = manualPathOverride.trim();
    if (manual.isNotEmpty) {
      final guard = _registry.capability<CliRemoteOverrideGuard>(cli);
      if (guard?.acceptRemoteOverride(manual) ?? true) return manual;
    }
    final capability = _registry.capability<CliExecutableCapability>(cli);
    if (capability == null) return null;
    return capability.locateRemote(run);
  }

  /// Adapts the profile worker's narrow exec facade into an
  /// [SshCommandRunner]. Production callers use this instead of borrowing a
  /// raw dartssh2 storage client.
  static SshCommandRunner runnerForStorage(
    SshClientFactory factory,
    SshProfile profile, {
    bool includeStderr = false,
    Duration? timeout,
  }) {
    return (command) async {
      final result = await factory.runOnStorage(
        profile,
        command,
        stderr: includeStderr,
        timeout: timeout ?? SshStorageIo.ioTimeout,
      );
      return SshCommandResult(
        exitCode: result.exitCode ?? 1,
        stdout: utf8.decode(result.stdout, allowMalformed: true),
        stderr: includeStderr
            ? utf8.decode(result.stderr, allowMalformed: true)
            : '',
      );
    };
  }
}
