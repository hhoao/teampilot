import 'package:teampilot_common/agent_id.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../capabilities/hook_support_capability.dart';
import '../hook/hook_entry.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../launch/config_profile_scope.dart';
import '../agent_ports.dart';
import '../resource/resource_assembly_error.dart';
import '../resource/resource_origin.dart';

/// Focused inputs needed by hook providers.
@immutable
class HookProviderContext {
  HookProviderContext({
    required this.cli,
    this.member,
    this.supportsHttp = true,
    Map<String, String> endpoints = const {},
    this.filesystem,
    this.hooksDirectory,
    this.scope,
    this.sourceId,
    this.hookSupport,
  }) : endpoints = Map.unmodifiable(endpoints);

  final AgentId cli;
  final TeamMemberConfig? member;
  final bool supportsHttp;
  final Map<String, String> endpoints;
  final AgentFileSystem? filesystem;
  final String? hooksDirectory;
  final LaunchProfileScope? scope;
  final String? sourceId;

  /// The CLI's hook table; assembly uses it to reject unsupported events
  /// without reaching into a registry.
  ///
  /// `null` means the caller did not wire a table (tests, tools that assemble
  /// without a registry): assembly then does **not** filter, because silently
  /// dropping every hook would be worse than accepting an unsupported one.
  /// An empty (non-null) table means "this CLI supports nothing" and rejects
  /// everything, as the fail-closed test expects.
  final HookSupportCapability? hookSupport;
}

/// A hook entry plus the provenance needed for diagnostics and deduplication.
@immutable
class HookContribution {
  HookContribution({
    required this.sourceId,
    required this.entry,
    required this.origin,
    int? effectiveLayer,
  }) : effectiveLayer = effectiveLayer ?? hookContributionLayer(origin.kind);

  final String sourceId;
  final HookEntry entry;
  final ContributionOrigin origin;
  final int effectiveLayer;
}

/// Stable precedence values used only for hook diagnostics and provenance.
/// Hook identity conflicts are never silently resolved by this value.
abstract final class HookContributionLayer {
  static const cliBuiltIn = 0;
  static const catalog = 1;
  static const plugin = 2;
  static const extension = 2;
  static const workspace = 3;
  static const expert = 4;
  static const team = 5;
  static const managed = 6;
}

int hookContributionLayer(ResourceOriginKind kind) => switch (kind) {
  ResourceOriginKind.cliBuiltIn => HookContributionLayer.cliBuiltIn,
  ResourceOriginKind.catalog => HookContributionLayer.catalog,
  ResourceOriginKind.plugin => HookContributionLayer.plugin,
  ResourceOriginKind.extension => HookContributionLayer.extension,
  ResourceOriginKind.workspace => HookContributionLayer.workspace,
  ResourceOriginKind.expert => HookContributionLayer.expert,
  ResourceOriginKind.team => HookContributionLayer.team,
  ResourceOriginKind.managed => HookContributionLayer.managed,
};

/// Supplies hook contributions without writing target configuration.
abstract interface class HookContributionProvider {
  String get providerId;

  FutureOr<Iterable<HookContribution>> provide(HookProviderContext context);
}

/// Optional sources (currently extensions and plugins) may fail closed locally
/// while allowing required user and managed hooks to continue to materialize.
abstract interface class HookContributionProviderOptional {
  bool get optional;
}

/// Optional diagnostics emitted while a provider reads and filters its source.
abstract interface class HookContributionProviderDiagnostics {
  List<ResourceAssemblyDiagnostic> get diagnostics;
}
