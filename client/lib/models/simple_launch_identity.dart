import 'package:teampilot_common/agent_id.dart';
import 'package:flutter/foundation.dart';

import 'agent_identity.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Denormalized Simple (unteamed) launch identity.
///
/// Persisted on [AppSession]. Create resolves once. Reconnect re-expands
/// provider/model/effort from the global preset when [presetId] is non-empty
/// (see [enrichSimpleLaunchIdentityFromPreset]). Empty [presetId] means the
/// session was detached via Custom continue chrome and must keep these fields.
@immutable
class SimpleLaunchIdentity {
  const SimpleLaunchIdentity({
    required this.cli,
    this.provider = '',
    this.model = '',
    this.effort = '',
    this.acpMode = '',
    this.acpConfig = const {},
    this.expertKey = '',
    this.presetId = '',
  });

  final AgentId cli;
  final String provider;
  final String model;
  final String effort;

  /// ACP session mode picked before the session opens; empty means the agent
  /// package's first declared mode (or the agent's own default).
  final String acpMode;

  /// ACP session config picks made before the session opened, by option id.
  final Map<String, String> acpConfig;
  final String expertKey;

  /// Follow switch and provenance. Non-empty: reconnect expands this preset.
  /// Empty: detached Custom launch; do not re-fetch a global preset.
  final String presetId;

  /// Create-time resolve: preset wins over explicit args; an empty provider is
  /// filled by [officialProviderId] when supplied (services pass the CLI's
  /// [ProviderCapability.defaultOfficialProviderId] — the model never
  /// switches on the agent identity).
  factory SimpleLaunchIdentity.resolve({
    AgentId? cli,
    CliPreset? preset,
    String? provider,
    String? model,
    String? effort,
    String? acpMode,
    Map<String, String> acpConfig = const {},
    String? expertKey,
    String? presetId,
    String? Function(AgentId cli)? officialProviderId,
  }) {
    final resolvedCli = preset == null ? (cli ?? kDefaultAgentId) : preset.cli;
    final fromPresetId = preset?.id.trim() ?? '';
    final resolvedPresetId = (presetId?.trim().isNotEmpty ?? false)
        ? presetId!.trim()
        : fromPresetId;

    var resolvedProvider = (preset?.provider.trim().isNotEmpty ?? false)
        ? preset!.provider.trim()
        : (provider?.trim() ?? '');
    if (resolvedProvider.isEmpty && officialProviderId != null) {
      resolvedProvider = officialProviderId(resolvedCli) ?? '';
    }

    final resolvedModel = (preset?.model.trim().isNotEmpty ?? false)
        ? preset!.model.trim()
        : (model?.trim() ?? '');
    final resolvedEffort = (preset?.effort.trim().isNotEmpty ?? false)
        ? preset!.effort.trim()
        : (effort?.trim() ?? '');

    return SimpleLaunchIdentity(
      cli: resolvedCli,
      provider: resolvedProvider,
      model: resolvedModel,
      effort: resolvedEffort,
      acpMode: acpMode?.trim() ?? '',
      acpConfig: acpConfig,
      expertKey: expertKey?.trim() ?? '',
      presetId: resolvedPresetId,
    );
  }

  SimpleLaunchIdentity copyWith({
    AgentId? cli,
    String? provider,
    String? model,
    String? effort,
    String? acpMode,
    Map<String, String>? acpConfig,
    String? expertKey,
    String? presetId,
  }) {
    return SimpleLaunchIdentity(
      cli: cli ?? this.cli,
      provider: provider ?? this.provider,
      model: model ?? this.model,
      effort: effort ?? this.effort,
      acpMode: acpMode ?? this.acpMode,
      acpConfig: acpConfig ?? this.acpConfig,
      expertKey: expertKey ?? this.expertKey,
      presetId: presetId ?? this.presetId,
    );
  }

  /// Defensive fallback for legacy rows whose provider predates persistence:
  /// fills the CLI's official default catalog id when unset.
  SimpleLaunchIdentity withOfficialDefaultProvider(
    String? Function(AgentId cli) resolveOfficialProvider,
  ) {
    if (provider.trim().isNotEmpty) return this;
    return copyWith(provider: resolveOfficialProvider(cli)?.trim() ?? '');
  }

  /// Apply identity onto an expert-pack member for staging / shell.
  TeamMemberConfig applyToMember(TeamMemberConfig member) {
    return member.copyWith(
      cli: cli,
      updateCli: true,
      provider: provider.isNotEmpty ? provider : member.provider,
      model: model.isNotEmpty ? model : member.model,
      effort: effort.isNotEmpty ? effort : member.effort,
      updateEffort: effort.isNotEmpty,
    );
  }

  Map<String, Object?> toJsonFields() => {
    'cli': cli.value,
    if (provider.isNotEmpty) 'provider': provider,
    if (model.isNotEmpty) 'model': model,
    if (effort.isNotEmpty) 'effort': effort,
    if (acpMode.isNotEmpty) 'acpMode': acpMode,
    if (acpConfig.isNotEmpty) 'acpConfig': acpConfig,
    if (expertKey.isNotEmpty) 'expertKey': expertKey,
    if (presetId.isNotEmpty) 'presetId': presetId,
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SimpleLaunchIdentity &&
            cli == other.cli &&
            provider == other.provider &&
            model == other.model &&
            effort == other.effort &&
            acpMode == other.acpMode &&
            mapEquals(acpConfig, other.acpConfig) &&
            expertKey == other.expertKey &&
            presetId == other.presetId;
  }

  @override
  int get hashCode =>
      Object.hash(
        cli,
        provider,
        model,
        effort,
        acpMode,
        Object.hashAll(
          acpConfig.entries.map((e) => Object.hash(e.key, e.value)),
        ),
        expertKey,
        presetId,
      );
}
