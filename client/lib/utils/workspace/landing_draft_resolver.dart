import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/models/agent_identity.dart';
import '../../models/cli_preset.dart';
import '../../models/landing_launch_context.dart';
import '../../models/simple_launch_identity.dart';
import '../../models/team_config.dart';
import '../../services/cli/preset_resolver.dart';
import '../../services/cli/registry/cli_tool_registry.dart';
import '../../services/home_workspace/landing_prefs_store.dart';
import '../../services/storage/home_storage.dart';

/// True when [draft] uses explicit Simple custom cli/provider/model/effort.
bool landingDraftIsCustom(LandingLaunchContext draft) =>
    draft.isPersonal && draft.cli != null;

/// Landing Simple submit: preset wins; otherwise explicit four-tuple / defaults.
SimpleLaunchIdentity resolveLandingSimpleLaunchIdentity({
  required List<CliPreset> presets,
  String? presetId,
  CliTool? cli,
  String? provider,
  String? model,
  String? effort,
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
      expertKey: expertKey,
      officialProviderId: _officialProviderId,
    );
  }
  return SimpleLaunchIdentity.resolve(
    cli: cli?.agentId,
    provider: provider,
    model: model,
    effort: effort,
    presetId: '',
    expertKey: expertKey,
    officialProviderId: _officialProviderId,
  );
}

String? _officialProviderId(AgentIdentityRef cli) =>
    CliToolRegistry.builtIn().defaultOfficialProviderId(cli);

/// Expands [identity.presetId] into provider/model/effort when the session
/// still follows that preset.
///
/// Following = non-empty [SimpleLaunchIdentity.presetId]. Detached Custom
/// rows have an empty presetId and are returned unchanged. If the preset is
/// missing or its CLI does not match [identity.cli], pinned fields are kept.
SimpleLaunchIdentity enrichSimpleLaunchIdentityFromPreset({
  required SimpleLaunchIdentity identity,
  required List<CliPreset> presets,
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
    officialProviderId: _officialProviderId,
  );
  return resolved.copyWith(cli: identity.cli);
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
  required AgentIdentityRef cli,
  required String provider,
  required String model,
  required String effort,
}) {
  return draft.copyWith(
    presetId: null,
    cli: cli.agentId,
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
    presetId: prefs.presetId,
    teamId: prefs.teamId,
    projectFolderPath: prefs.projectFolderPath,
    expertKey: prefs.expertKey,
    workingDirectoryPath: prefs.workingDirectoryPath,
    cli: prefs.cli?.agentId,
    provider: prefs.provider,
    model: prefs.model,
    effort: prefs.effort,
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
      presetId: draft.presetId,
      teamId: draft.teamId,
      projectFolderPath: draft.projectFolderPath,
      expertKey: draft.expertKey,
      workingDirectoryPath: draft.workingDirectoryPath,
      cli: draft.cli == null ? null : legacyCliOf(draft.cli!),
      provider: draft.provider,
      model: draft.model,
      effort: draft.effort,
    ),
  );
}
