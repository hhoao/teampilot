import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import 'agent_capability_catalog.dart';

/// Where a CLI's launch string came from.
enum CliExecutableOrigin {
  /// The user pinned a path (Settings → CLI executable path).
  configured,

  /// A capability resolved it (vendor install layout) or startup discovery saw
  /// it on `PATH` / in a login shell.
  located,

  /// Nothing resolved it: the value is the CLI's own command name.
  fallback,
}

/// Outcome of resolving which binary to launch for a CLI.
final class CliExecutableResolution {
  const CliExecutableResolution({
    required this.executable,
    required this.origin,
    this.diagnostics = '',
  });

  /// What the CLI should be started as — an absolute path for [configured] and
  /// [located], the bare command name for [fallback].
  final String executable;

  final CliExecutableOrigin origin;

  /// Why a configured path looks unusable, or why nothing was found. Empty when
  /// nothing is obviously wrong.
  final String diagnostics;

  /// Whether a path (not a bare command name) was resolved.
  ///
  /// A [fallback] may still be startable — that is [CliSpawnPath]'s question,
  /// not this layer's, because only the spawn site knows the environment the
  /// child will run with.
  bool get isPath => origin != CliExecutableOrigin.fallback;
}

/// The single place that decides **which binary** runs for a CLI.
///
/// Precedence — user intent first, then what the machine already knows about:
///   1. [CliPreferredLaunchExecutable] (repairs stale configured paths and
///      folds in vendor install layouts such as `~/.qoder-cn`),
///   2. the user-configured path,
///   3. the path startup discovery found,
///   4. the CLI's own command name.
///
/// Deliberately **does not** search `PATH` or decide startability: remote/SSH
/// launches need the bare command name, and only a local spawn knows the
/// environment the child will get. Local startability is [CliSpawnPath]'s job,
/// applied at the spawn boundary.
final class CliExecutableResolver {
  CliExecutableResolver({
    required AgentCapabilityCatalog registry,
    required String Function(AgentId cli) userPathFor,
    required String Function(AgentId cli) discoveredPathFor,
    CliSpawnPath spawnPath = CliSpawnPath.platform,
  }) : _registry = registry,
       _userPathFor = userPathFor,
       _discoveredPathFor = discoveredPathFor,
       _spawnPath = spawnPath;

  final AgentCapabilityCatalog _registry;
  final String Function(AgentId cli) _userPathFor;
  final String Function(AgentId cli) _discoveredPathFor;

  /// Normalizes npm shims (`.cmd` siblings) and explains a stale configured
  /// path — never used to pick a different binary.
  final CliSpawnPath _spawnPath;

  CliExecutableResolution resolve(AgentId cli) {
    final userPath = _userPathFor(cli).trim();
    final discovered = _discoveredPathFor(cli).trim();
    final preferred =
        _registry
            .capability<CliPreferredLaunchExecutable>(cli)
            ?.preferLaunchExecutable(
              userPath: userPath,
              discoveredPath: discovered,
            )
            ?.trim() ??
        '';

    // First non-empty candidate wins even when it is missing on disk: silently
    // switching to another install would surprise the user, and the spawn
    // boundary reports the missing file precisely.
    for (final candidate in [preferred, userPath, discovered]) {
      if (candidate.isEmpty) continue;
      final spawnable = _spawnPath.tryResolve(candidate);
      return CliExecutableResolution(
        executable: spawnable ?? candidate,
        origin: candidate == userPath
            ? CliExecutableOrigin.configured
            : CliExecutableOrigin.located,
        diagnostics: spawnable == null
            ? 'Configured executable does not exist: $candidate. Re-pick it in '
                  'Settings or reinstall the CLI.'
            : '',
      );
    }

    final name =
        _registry
            .capability<CliExecutableCapability>(cli)
            ?.defaultExecutableName ??
        cli.value;
    return CliExecutableResolution(
      executable: name,
      origin: CliExecutableOrigin.fallback,
      diagnostics:
          'No configured path, capability layout or discovery result provides '
          '$name.',
    );
  }
}
