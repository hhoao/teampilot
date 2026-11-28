import 'package:teampilot_common/agent_id.dart';
import 'dart:convert';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../ssh/ssh_client_factory.dart';
import '../ssh/ssh_storage_io.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show SshCommandResult, SshCommandRunner, CliExecutableCapability;
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show DefaultRemoteCliLocator;

/// Resolves the absolute path of a CLI on a remote work machine (P3c). Per-target
/// manual override wins; otherwise the CLI's [CliExecutableCapability] probes
/// over the injected [SshCommandRunner]. Generalizes the former
/// flashskyai-only `RemoteFlashskyaiCliLocator` across all 5 CLIs.
class RemoteCliLocator {
  RemoteCliLocator({AgentCapabilityCatalog? registry})
    : _registry = registry ?? AgentCatalog.instance;

  final AgentCapabilityCatalog _registry;

  Future<String?> resolve({
    required AgentId cli,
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
