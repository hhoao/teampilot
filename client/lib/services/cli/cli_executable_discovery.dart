import 'package:teampilot/services/cli/remote_cli_locator.dart';
import 'package:teampilot_common/agent_id.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';

/// Locates CLI executables on the local machine or over SSH using registry
/// metadata — no per-CLI special cases in bootstrap.
class CliExecutableDiscovery {
  CliExecutableDiscovery({required AgentCapabilityCatalog registry})
    : _registry = registry;

  final AgentCapabilityCatalog _registry;

  Iterable<AgentId> get _localDiscoverable => _registry.launchable
      .map((definition) => definition.id)
      .where(
        (cli) => _registry.capability<CliExecutableCapability>(cli) != null,
      );

  Iterable<AgentId> get _remoteDiscoverable => _localDiscoverable.where(
    (cli) => _registry.capability<CliExecutableCapability>(cli) != null,
  );

  Future<Map<AgentId, String>> locateLocal({
    ProcessRunner runner = cliToolDefaultProcessRun,
    bool includeShellFallback = true,
  }) async {
    final located = <AgentId, String>{};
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
    AgentId cli, {
    ProcessRunner runner = cliToolDefaultProcessRun,
    bool includeShellFallback = true,
  }) {
    return _locateLocalCli(
      cli,
      runner: runner,
      includeShellFallback: includeShellFallback,
    );
  }

  /// Resolves one local binary by executable name.
  ///
  /// Install flows resolve through this instead of a bare PATH lookup: a CLI
  /// that owns [name] may only be findable through its own
  /// [CliLocalExecutableLocator] (official install dirs, versioned binaries).
  /// Names with no owning CLI — ACP adapters, `node`, `npm` — go to PATH.
  Future<String?> locateLocalByName(
    String name, {
    ProcessRunner runner = cliToolDefaultProcessRun,
    bool includeShellFallback = true,
    bool? isWindowsOverride,
  }) async {
    for (final cli in _localDiscoverable) {
      final resolver = _registry.capability<CliExecutableCapability>(cli);
      if (resolver == null || resolver.defaultExecutableName != name) continue;
      return _locateLocalCli(
        cli,
        runner: runner,
        includeShellFallback: includeShellFallback,
        isWindowsOverride: isWindowsOverride,
      );
    }
    final path = await CliToolLocator(name).locate(
      runner: runner,
      includeShellFallback: includeShellFallback,
      isWindowsOverride: isWindowsOverride,
    );
    return _nonEmpty(path);
  }

  Future<String?> _locateLocalCli(
    AgentId cli, {
    required ProcessRunner runner,
    required bool includeShellFallback,
    bool? isWindowsOverride,
  }) async {
    final custom = _registry.capability<CliLocalExecutableLocator>(cli);
    if (custom != null) {
      final path = await custom.locateLocal(
        runner: runner,
        includeShellFallback: includeShellFallback,
      );
      return _nonEmpty(path);
    }
    final resolver = _registry.capability<CliExecutableCapability>(cli);
    if (resolver == null) return null;
    final path = await CliToolLocator(resolver.defaultExecutableName).locate(
      runner: runner,
      includeShellFallback: includeShellFallback,
      isWindowsOverride: isWindowsOverride,
    );
    return _nonEmpty(path);
  }

  static String? _nonEmpty(String? path) {
    final trimmed = path?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<Map<AgentId, String>> locateRemote({
    required SshCommandRunner run,
  }) async {
    final locator = RemoteCliLocator(registry: _registry);
    final located = <AgentId, String>{};
    for (final cli in _remoteDiscoverable) {
      final path = await locator.resolve(cli: cli, run: run);
      if (path != null && path.isNotEmpty) {
        located[cli] = path;
      }
    }
    return located;
  }

  Future<String?> locateRemoteCli({
    required AgentId cli,
    required SshCommandRunner run,
  }) {
    return RemoteCliLocator(registry: _registry).resolve(cli: cli, run: run);
  }
}
