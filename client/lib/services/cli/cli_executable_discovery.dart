import 'package:teampilot/services/cli/remote_cli_locator.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_common/agent_id.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'registry/cli_tool_registry.dart';

/// Locates CLI executables on the local machine or over SSH using registry
/// metadata — no per-CLI special cases in bootstrap.
class CliExecutableDiscovery {
  CliExecutableDiscovery({CliToolRegistry? registry})
    : _registry = registry ?? CliToolRegistry.builtIn();

  final CliToolRegistry _registry;

  Iterable<AgentIdentityRef> get _localDiscoverable => _registry.launchable
      .map((definition) => definition.id)
      .where(
        (cli) => _registry.capability<CliExecutableCapability>(cli) != null,
      );

  Iterable<AgentIdentityRef> get _remoteDiscoverable =>
      _localDiscoverable.where(
        (cli) => _registry.capability<CliExecutableCapability>(cli) != null,
      );

  Future<Map<AgentIdentityRef, String>> locateLocal({
    ProcessRunner runner = cliToolDefaultProcessRun,
    bool includeShellFallback = true,
  }) async {
    final located = <AgentIdentityRef, String>{};
    final discoveries = await Future.wait([
      for (final cli in _localDiscoverable)
        () async {
          final path = await _locateLocalCli(
            cli,
            runner: runner,
            includeShellFallback: includeShellFallback,
          );
          if (path == null || path.isEmpty) return null;
          return MapEntry(cli, path);
        }(),
    ]);
    for (final entry in discoveries) {
      if (entry != null) located[entry.key] = entry.value;
    }
    return located;
  }

  Future<String?> locateLocalCli(
    AgentIdentityRef cli, {
    ProcessRunner runner = cliToolDefaultProcessRun,
    bool includeShellFallback = true,
  }) {
    return _locateLocalCli(
      cli,
      runner: runner,
      includeShellFallback: includeShellFallback,
    );
  }

  Future<String?> _locateLocalCli(
    AgentIdentityRef cli, {
    required ProcessRunner runner,
    required bool includeShellFallback,
  }) async {
    final custom = _registry.capability<CliLocalExecutableLocator>(cli);
    if (custom != null) {
      final path = await custom.locateLocal(
        runner: runner,
        includeShellFallback: includeShellFallback,
      );
      final trimmed = path?.trim() ?? '';
      return trimmed.isEmpty ? null : trimmed;
    }
    final resolver = _registry.capability<CliExecutableCapability>(cli);
    if (resolver == null) return null;
    final path = await CliToolLocator(
      resolver.defaultExecutableName,
    ).locate(runner: runner, includeShellFallback: includeShellFallback);
    final trimmed = path?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<Map<AgentIdentityRef, String>> locateRemote({
    required SshCommandRunner run,
  }) async {
    final locator = RemoteCliLocator(registry: _registry);
    final located = <AgentIdentityRef, String>{};
    for (final cli in _remoteDiscoverable) {
      final path = await locator.resolve(cli: cli, run: run);
      if (path != null && path.isNotEmpty) {
        located[cli] = path;
      }
    }
    return located;
  }

  Future<String?> locateRemoteCli({
    required AgentIdentityRef cli,
    required SshCommandRunner run,
  }) {
    return RemoteCliLocator(registry: _registry).resolve(cli: cli, run: run);
  }
}
