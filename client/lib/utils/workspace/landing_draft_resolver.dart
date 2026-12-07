import 'package:teampilot_common/agent_id.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../models/landing_launch_context.dart';
import '../../models/simple_launch_identity.dart';
import '../../services/cli/preset_resolver.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import '../../services/home_workspace/landing_prefs_store.dart';
import '../../services/storage/home_storage.dart';

/// True when [draft] uses explicit Simple custom cli/provider/model/effort.
bool landingDraftIsCustom(LandingLaunchContext draft) =>
    draft.isPersonal && draft.cli != null;

/// Landing Simple submit: preset wins; otherwise explicit four-tuple / defaults.
SimpleLaunchIdentity resolveLandingSimpleLaunchIdentity({
  required List<CliPreset> presets,
  required AgentCapabilityCatalog registry,
  String? presetId,
  AgentId? cli,
  String? provider,
  String? model,
  String? effort,
  String? acpMode,
  Map<String, String> acpConfig = const {},
  String? expertKey,
}) {
  final trimmedPresetId = presetId?.trim() ?? '';
  final preset = trimmedPresetId.isEmpty
      ? null
      : presetById(trimmedPresetId, presets);
  if (preset != null) {
    return SimpleLaunchIdentity.resolve(
      preset: preset,
      presetId: presetId,
      acpMode: acpMode,
      acpConfig: acpConfig,
      expertKey: expertKey,
      officialProviderId: (cli) => registry
          .capability<ProviderCapability>(cli)
          ?.defaultOfficialProviderId,
    );
  }
  return SimpleLaunchIdentity.resolve(
    cli: cli,
    provider: provider,
    model: model,
    effort: effort,
    acpMode: acpMode,
    acpConfig: acpConfig,
    presetId: '',
    expertKey: expertKey,
    officialProviderId: (cli) =>
        registry.capability<ProviderCapability>(cli)?.defaultOfficialProviderId,
  );
}

/// Expands [identity.presetId] into provider/model/effort when the session
/// still follows that preset.
///
/// Following = non-empty [SimpleLaunchIdentity.presetId]. Detached Custom
/// rows have an empty presetId and are returned unchanged. If the preset is
/// missing or its CLI does not match [identity.cli], pinned fields are kept.
SimpleLaunchIdentity enrichSimpleLaunchIdentityFromPreset({
  required SimpleLaunchIdentity identity,
  required List<CliPreset> presets,
  required AgentCapabilityCatalog registry,
}) {
  final presetId = identity.presetId.trim();
  if (presetId.isEmpty) return identity;
  final preset = presetById(presetId, presets);
  if (preset == null) return identity;
  if (preset.cli != identity.cli) return identity;
  final resolved = SimpleLaunchIdentity.resolve(
    preset: preset,
    presetId: presetId,
    cli: identity.cli,
    expertKey: identity.expertKey,
    officialProviderId: (cli) =>
        registry.capability<ProviderCapability>(cli)?.defaultOfficialProviderId,
  );
  // The preset carries no ACP mode; keep the one this session was launched in.
  return resolved.copyWith(
    cli: identity.cli,
    acpMode: identity.acpMode,
    acpConfig: identity.acpConfig,
  );
}

/// Select a global preset and clear any custom four-tuple.
LandingLaunchContext landingDraftSelectingPreset(
  LandingLaunchContext draft,
  String presetId,
) {
  return draft.copyWith(
    presetId: presetId,
    cli: null,
    provider: null,
    model: null,
    effort: null,
  );
}

/// Confirm custom launch and clear preset provenance.
LandingLaunchContext landingDraftSelectingCustom(
  LandingLaunchContext draft, {
  required AgentId cli,
  required String provider,
  required String model,
  required String effort,
}) {
  return draft.copyWith(
    presetId: null,
    cli: cli,
    provider: provider,
    model: model,
    effort: effort,
  );
}

/// When [draft] is personal with no preset and no custom launch, pick [presets].first.
LandingLaunchContext seedLandingDraftPresetDefault(
  LandingLaunchContext draft,
  List<CliPreset> presets,
) {
  if (!draft.isPersonal) return draft;
  if (draft.presetId?.trim().isNotEmpty == true) return draft;
  if (draft.cli != null) return draft;
  final first = presets.firstOrNull;
  if (first == null) return draft;
  return landingDraftSelectingPreset(draft, first.id);
}

/// Loads persisted compose-landing draft for a workspace (local to landing UI).
///
/// Landing drafts carry no permission policy; launch contexts supply full access.
Future<LandingLaunchContext> resolveLandingDraft({
  required String workspaceId,
  required HomeStorage storage,
  LandingPrefsStore? store,
}) async {
  final prefs = await (store ?? LandingPrefsStore(storage: storage)).prefsFor(
    workspaceId,
  );
  if (prefs == null) {
    return const LandingLaunchContext(isPersonal: true);
  }
  return LandingLaunchContext(
    isPersonal: prefs.isPersonal,
    generateLaunch: prefs.generateLaunch,
    autoCreateWorktree: prefs.autoCreateWorktree,
    presetId: prefs.presetId,
    teamId: prefs.teamId,
    projectFolderPath: prefs.projectFolderPath,
    expertKey: prefs.expertKey,
    workingDirectoryPath: prefs.workingDirectoryPath,
    cli: prefs.cli,
    provider: prefs.provider,
    model: prefs.model,
    effort: prefs.effort,
    acpMode: prefs.acpMode,
    acpConfig: prefs.acpConfig,
  );
}

Future<void> persistLandingDraft(
  String workspaceId,
  LandingLaunchContext draft, {
  required HomeStorage storage,
  LandingPrefsStore? store,
}) {
  return (store ?? LandingPrefsStore(storage: storage)).save(
    workspaceId,
    LandingPrefs(
      isPersonal: draft.isPersonal,
      generateLaunch: draft.generateLaunch,
      autoCreateWorktree: draft.autoCreateWorktree,
      presetId: draft.presetId,
      teamId: draft.teamId,
      projectFolderPath: draft.projectFolderPath,
      expertKey: draft.expertKey,
      workingDirectoryPath: draft.workingDirectoryPath,
      cli: draft.cli,
      provider: draft.provider,
      model: draft.model,
      effort: draft.effort,
      acpMode: draft.acpMode,
      acpConfig: draft.acpConfig,
    ),
  );
}

/// Landing: selecting a concrete expert switches to Simple and clears any team.
/// A blank key means "no expert" and must not change the current mode or team.
LandingLaunchContext landingDraftSelectingExpert(
  LandingLaunchContext draft,
  String? expertKey,
) {
  final key = expertKey?.trim() ?? '';
  if (key.isEmpty) {
    return draft.copyWith(expertKey: null);
  }
  return draft.copyWith(
    isPersonal: true,
    generateLaunch: false,
    expertKey: key,
    teamId: null,
  );
}

/// Landing: selecting a concrete team switches to Team and clears any expert.
LandingLaunchContext landingDraftSelectingTeam(
  LandingLaunchContext draft,
  String teamId,
) {
  return draft.copyWith(
    isPersonal: false,
    generateLaunch: false,
    expertKey: null,
    teamId: teamId,
  );
}

/// Landing: switching to AI team generation keeps the last team id but clears
/// any expert so the expert/simple/team states stay mutually exclusive.
LandingLaunchContext landingDraftSelectingGenerate(LandingLaunchContext draft) {
  return draft.copyWith(
    isPersonal: false,
    generateLaunch: true,
    expertKey: null,
  );
}

/// Landing: clearing the expert keeps Simple with no expert.
LandingLaunchContext landingDraftClearingExpert(LandingLaunchContext draft) {
  return draft.copyWith(expertKey: null);
}

/// Landing: clearing the team returns to Simple with no expert.
LandingLaunchContext landingDraftClearingTeam(LandingLaunchContext draft) {
  return draft.copyWith(
    isPersonal: true,
    generateLaunch: false,
    teamId: null,
    expertKey: null,
  );
}
