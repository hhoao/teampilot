import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import '../../../models/team_config.dart';
import 'built_in_cli_tools.dart';
import 'capabilities/cli_session_capability.dart';
import 'capabilities/cli_launch_security_capability.dart';
import 'capabilities/cli_transport_capability.dart';
import 'capabilities/noop_cli_session_capability.dart';
import 'capabilities/provider_capability.dart';
import 'capabilities/team_behavior_capability.dart';
import 'cli_bootstrap.dart';
import 'cli_capability.dart';
import 'cli_tool_definition.dart';

class CliToolRegistry implements ResourceProviderLookup {
  CliToolRegistry._();

  static CliToolRegistry? _builtIn;

  /// Null until [configure] runs — the pre-configure registration serves
  /// launch-arg assembly only; its capabilities throw on storage use.
  CliBootstrap? _bootstrap;

  /// Single built-in registry for all default (non-injected) call sites.
  factory CliToolRegistry.builtIn() {
    return _builtIn ??= () {
      final registry = CliToolRegistry._();
      registerBuiltInCliTools(registry);
      return registry;
    }();
  }

  /// Injects runtime services (model catalogs, …) after storage bootstrap.
  void configure(CliBootstrap bootstrap) {
    _bootstrap = bootstrap;
    registerBuiltInCliTools(this, bootstrap: _bootstrap);
  }

  CliBootstrap? get bootstrap => _bootstrap;

  factory CliToolRegistry() => CliToolRegistry._();

  final _definitions = <String, CliToolDefinition>{};

  void register(CliToolDefinition definition) {
    _definitions[definition.id.value] = definition;
  }

  CliToolDefinition? tryGet(AgentIdentityRef id) => _definitions[id.value];

  /// Appends host-owned capabilities to an already registered CLI.
  ///
  /// Some contracts (session-home materialization) need host types and can
  /// only live in the app, while the CLI definition is owned by its agent
  /// package. Wrapping keeps a single registry entry per CLI, so
  /// `capability<T>()` finds both halves.
  void decorate(AgentIdentityRef id, Iterable<CliCapability> extra) {
    final def = _definitions[id.value];
    if (def == null) {
      throw StateError('decorate: ${id.value} is not registered');
    }
    _definitions[id.value] = _DecoratedCliTool(def, extra.toList());
  }

  T? capability<T extends CliCapability>(AgentIdentityRef id) {
    final def = _definitions[id.value];
    if (def == null) return null;
    for (final cap in def.capabilities) {
      if (cap is T) return cap;
    }
    return null;
  }

  Iterable<T> capabilitiesOf<T extends CliCapability>(AgentIdentityRef id) {
    final def = _definitions[id.value];
    if (def == null) return <T>[];
    return def.capabilities.whereType<T>();
  }

  /// Returns all definition entries implementing an unconstrained Provider
  /// interface, preserving the definition's semantic order.
  Iterable<T> providersOf<T>(AgentIdentityRef id) {
    final def = _definitions[id.value];
    if (def == null) return <T>[];
    return def.capabilities.whereType<T>();
  }

  Iterable<CliToolDefinition> get launchable =>
      _definitions.values.where((d) => d.isLaunchSupported);

  /// CLIs that may back [TeamMode.native] (first-party multi-agent teams).
  Iterable<CliToolDefinition> get nativeTeamLaunchable => launchable.where(
    (d) => capability<TeamBehaviorCapability>(d.id)?.supportsNativeTeam == true,
  );

  bool supportsNativeTeam(AgentIdentityRef id) =>
      capability<TeamBehaviorCapability>(id)?.supportsNativeTeam == true;

  MemberAgentPresetStyle? memberAgentPresetStyle(AgentIdentityRef id) =>
      capability<TeamBehaviorCapability>(id)?.agentPresetStyle;

  bool supportsMemberAgentPreset(AgentIdentityRef id) =>
      memberAgentPresetStyle(id) != null;

  /// Whether [id] can only launch over ACP (no PTY fallback) — Gemini,
  /// CodeBuddy and Qoder. Session create and compose treat these as ACP
  /// without a user opt-in; a null [id] is never ACP-only.
  bool launchesAcpOnly(AgentIdentityRef? id) {
    if (id == null) return false;
    return capability<CliTransportCapability>(id)?.acpOnly ?? false;
  }

  /// Whether [id] can launch over [transport].
  bool supportsTransport(AgentIdentityRef id, CliTransport transport) =>
      capability<CliTransportCapability>(id)?.supports(transport) ?? false;

  Iterable<CliToolDefinition> get all => _definitions.values;

  Iterable<CliToolDefinition> withCapability<T extends CliCapability>() =>
      _definitions.values.where((d) => d.capabilities.any((c) => c is T));

  /// Session capability for [cli], or a no-op that allows connect immediately.
  CliSessionCapability lifecycleFor(AgentIdentityRef cli) =>
      capability<CliSessionCapability>(cli) ?? const NoopCliSessionCapability();

  CliLaunchSecurityCapability launchSecurityFor(AgentIdentityRef id) {
    final launchSecurity = capability<CliLaunchSecurityCapability>(id);
    if (launchSecurity == null) {
      throw StateError(
        'CLI ${id.value} must register CliLaunchSecurityCapability',
      );
    }
    return launchSecurity;
  }

  /// Official catalog id used when a Simple launch provider is unset (see
  /// [ProviderCapability.defaultOfficialProviderId]).
  String? defaultOfficialProviderId(AgentIdentityRef cli) =>
      capability<ProviderCapability>(cli)?.defaultOfficialProviderId;
}

/// A registered definition plus host-owned capabilities.
final class _DecoratedCliTool implements CliToolDefinition {
  _DecoratedCliTool(this._inner, this._extra);

  final CliToolDefinition _inner;
  final List<CliCapability> _extra;

  @override
  AgentIdentityRef get id => _inner.id;
  @override
  bool get isLaunchSupported => _inner.isLaunchSupported;
  @override
  Iterable<CliCapability> get capabilities => [
    ..._inner.capabilities,
    ..._extra,
  ];
}
