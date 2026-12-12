import 'dart:async';
import 'dart:math' as math;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../models/cli_update_entry.dart';
import '../../utils/logging/logger.dart';
import 'agent_capability_catalog.dart';
import 'cli_version_display.dart';

typedef CliInstalledVersionProbe = Future<String?> Function(String path);

/// One current work plane: how to read a CLI's installed version.
sealed class CliUpdatePlane {
  const CliUpdatePlane({required this.id});

  /// `local`, `termux:default`, or `ssh:<profileId>`.
  final String id;

  Future<String?> installedVersion(AgentId cli);
}

final class LocalCliUpdatePlane extends CliUpdatePlane {
  LocalCliUpdatePlane({
    super.id = 'local',
    required this.executablePathOf,
    required this.probe,
    this.onResolved,
  });

  final String Function(AgentId cli) executablePathOf;
  final CliInstalledVersionProbe probe;

  /// Local-only write-back hook so the settings card sees the same versions.
  final void Function(AgentId cli, String installed, String latest)? onResolved;

  @override
  Future<String?> installedVersion(AgentId cli) async {
    final path = executablePathOf(cli).trim();
    if (path.isEmpty) return null;
    return probe(path);
  }
}

final class RemoteCliUpdatePlane extends CliUpdatePlane {
  const RemoteCliUpdatePlane({
    required super.id,
    required this.remoteInstalledVersionOf,
  });

  final Future<String?> Function(AgentId cli) remoteInstalledVersionOf;

  @override
  Future<String?> installedVersion(AgentId cli) =>
      remoteInstalledVersionOf(cli);
}

final class CliUpdateCheckResult {
  const CliUpdateCheckResult({
    required this.entries,
    required this.checkedCount,
  });

  /// Only CLIs with a newer version.
  final List<CliUpdateEntry> entries;

  /// Installed CLIs that have a version source and completed a comparison.
  final int checkedCount;
}

/// Batch-detects CLI updates for one plane.
///
/// Candidate selection is capability-only: a launchable CLI needs both
/// [CliExecutableCapability] and [CliLatestVersionCapability]. A per-CLI
/// failure is logged and skipped; it never aborts the batch.
class CliUpdateChecker {
  CliUpdateChecker({required this.registry, LatestVersionIo? versionIo})
    : _versionIo = versionIo ?? CliVersionProbe();

  static const int _localConcurrency = 4;
  static const int _remoteConcurrency = 2;

  final AgentCapabilityCatalog registry;
  final LatestVersionIo _versionIo;

  Future<CliUpdateCheckResult> check(CliUpdatePlane plane) async {
    final candidates = <AgentId>[
      for (final definition in registry.launchable)
        if (_isUpdatableCandidate(definition.id)) definition.id,
    ];
    final limit = plane is LocalCliUpdatePlane
        ? _localConcurrency
        : _remoteConcurrency;
    final rows = await _mapBounded(
      candidates,
      limit,
      (cli) => _checkCli(plane, cli),
    );

    final entries = <CliUpdateEntry>[];
    var checkedCount = 0;
    for (final row in rows) {
      if (row == null) continue;
      checkedCount++;
      if (row.update) entries.add(row.entry);
    }
    entries.sort((a, b) => a.cli.value.compareTo(b.cli.value));
    return CliUpdateCheckResult(entries: entries, checkedCount: checkedCount);
  }

  /// A launchable CLI is updatable only when it can be installed and declares a
  /// latest-version source; a version source alone would show a dead button.
  bool _isUpdatableCandidate(AgentId cli) {
    final executable = registry.capability<CliExecutableCapability>(cli);
    if (executable == null || !executable.supportsInstaller) return false;
    return registry.capability<CliLatestVersionCapability>(cli) != null;
  }

  Future<({bool update, CliUpdateEntry entry})?> _checkCli(
    CliUpdatePlane plane,
    AgentId cli,
  ) async {
    try {
      final installed = await plane.installedVersion(cli);
      if (installed == null || installed.trim().isEmpty) return null;
      final source = registry
          .capability<CliLatestVersionCapability>(cli)
          ?.latestVersionSource;
      if (source == null) return null;
      final latest = await source.latestVersion(_versionIo);
      if (latest == null || latest.trim().isEmpty) return null;

      final path = plane is LocalCliUpdatePlane
          ? plane.executablePathOf(cli).trim()
          : null;
      final entry = CliUpdateEntry(
        cli: cli,
        installed: installed,
        latest: latest,
        executablePath: path,
      );
      if (plane is LocalCliUpdatePlane) {
        plane.onResolved?.call(cli, installed, latest);
      }
      return (
        update: isVersionUpdateAvailable(installed: installed, latest: latest),
        entry: entry,
      );
    } catch (error) {
      appLogger.w('[cli-update] check failed for ${cli.value}: $error');
      return null;
    }
  }
}

Future<List<R?>> _mapBounded<T, R>(
  List<T> items,
  int limit,
  Future<R?> Function(T item) run,
) async {
  final results = List<R?>.filled(items.length, null);
  final workers = math.min(limit, items.length);
  var next = 0;

  Future<void> worker() async {
    while (true) {
      final index = next++;
      if (index >= items.length) return;
      results[index] = await run(items[index]);
    }
  }

  await Future.wait([for (var i = 0; i < workers; i++) worker()]);
  return results;
}
