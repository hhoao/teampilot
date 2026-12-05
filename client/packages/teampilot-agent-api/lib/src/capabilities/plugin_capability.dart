import 'package:teampilot_common/agent_id.dart';
import 'package:flutter/foundation.dart';

import 'package:teampilot_common/teampilot_common.dart';

import '../agent_capability.dart';
import '../agent_ports.dart';
import '../host/agent_one_shot_runner.dart';
import '../resource/agent_config_plan.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../storage/runtime_layout.dart';
import 'plugin_manifest_paths.dart';
import 'resource_representation.dart';

/// Component kinds a plugin bundle may carry.
enum PluginComponentKind { skills, agents, commands, hooks, mcp, rules, apps }

/// Which process owns the final plugin installation inside a CLI runtime.
enum PluginRuntimeOwnership { teamPilot, native }

/// Inputs for [PluginCapability.provision].
@immutable
class PluginProvisionContext {
  const PluginProvisionContext({
    required this.fs,
    required this.teampilotRoot,
    required this.configDir,
    required this.bundlePoolDir,
    required this.enabledPluginIds,
    required this.installedCatalog,
    required this.layout,
    required this.tool,
    this.memberProvisionJson,
    this.assembledMcpServers = const [],
    this.hostOneShotRunner,
    this.executable,
    this.pathPrepend = const [],
    this.configPlanExecutor,
  });

  final AgentWritableFileSystem fs;
  final String teampilotRoot;
  final String configDir;
  final String bundlePoolDir;
  final List<String> enabledPluginIds;
  final List<Plugin> installedCatalog;
  final RuntimeLayout layout;
  final AgentId tool;
  final String? memberProvisionJson;
  final List<McpServerSpec> assembledMcpServers;

  /// Host runner used by capabilities whose CLI owns installation.
  final AgentOneShotRunner? hostOneShotRunner;

  /// Resolved executable for the target host, when native installation is used.
  final String? executable;

  /// Target-runtime paths required by native CLI shims, such as Node's bin
  /// directory for npm-installed commands.
  final List<String> pathPrepend;

  /// Applies config plans produced while provisioning (plugin-owned MCP
  /// merges) on the host interpreter.
  final AgentConfigPlanExecutor? configPlanExecutor;

  Future<ApplyResult> applyConfigPlan(ApplyPlan plan) {
    final executor = configPlanExecutor;
    if (executor == null) {
      throw StateError('The host did not install a config plan executor');
    }
    return executor(fs, plan);
  }
}

/// PluginHub contract: plugin materialization + marketplace consumption +
/// remote shared dep seeding.
abstract interface class PluginCapability implements AgentCapability {
  bool get writesAssembledMcp => false;

  /// Which process owns the final plugin installation.
  PluginRuntimeOwnership get runtimeOwnership;

  /// On-disk manifest layout this CLI reads. `null` ⇒ decomposition only.
  PluginManifestPaths? get manifestPaths;

  /// Path segments (relative to the CONFIG_DIR) of the directory holding
  /// materialized plugin bundles — e.g. `['plugins']`, or cursor's
  /// `['plugins', 'local']`. Used by member-config inspection to list bundles.
  List<String> get memberPluginsSubpath;

  /// Components this CLI loads from a bundle.
  Set<PluginComponentKind> get supported;

  Future<void> provision(PluginProvisionContext ctx);

  /// Whether this CLI consumes marketplace plugins from CONFIG_DIR.
  ///
  /// Only claude, flashskyai, and cursor consume marketplaces.
  bool get consumesMarketplaces;

  /// Whether this CLI needs shared plugin deps seeded on the remote home
  /// before provider reconciliation.
  bool get needsSharedPluginDepsBeforeReconcile;

  Future<void> seedSharedPluginDeps({
    required AgentWritableFileSystem homeFs,
    required String homeRoot,
  });

  /// Subdirectory (relative to the CONFIG_DIR) where plugin entries live, for
  /// `linkedDirectory` kinds (e.g. 'plugins', or cursor's 'plugins/local').
  String get pluginsSubdir;

  /// How plugins are represented inside the CLI's CONFIG_DIR.
  ResourceRepresentation get pluginsRepresentation;
}

const neutralPluginManifestPaths = PluginManifestPaths(
  manifestDirName: '.plugin',
  fallbackManifestDirName: '.claude-plugin',
);

const codexPluginManifestPaths = PluginManifestPaths(
  manifestDirName: '.codex-plugin',
  fallbackManifestDirName: '.claude-plugin',
);

const cursorPluginManifestPaths = PluginManifestPaths(
  manifestDirName: '.cursor-plugin',
  fallbackManifestDirName: '.claude-plugin',
);
