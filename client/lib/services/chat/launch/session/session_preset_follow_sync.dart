import 'package:teampilot_common/agent_id.dart';

import '../../../../models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../../models/session_continue_overrides.dart';
import '../../../../repositories/session_repository.dart';
import '../../../../utils/workspace/landing_draft_resolver.dart';
import '../../../cli/preset_resolver.dart';
import '../../../cli/agent_capability_catalog.dart';

Future<void> persistFollowedSession({
  required SessionRepository repo,
  required AppSession patched,
  required bool isSimple,
}) {
  if (isSimple) {
    return repo.updateSimpleLaunchIdentity(
      patched.sessionId,
      provider: patched.provider,
      model: patched.model,
      effort: patched.effort,
    );
  }
  return repo.updateContinueOverrides(
    patched.sessionId,
    patched.continueOverrides,
  );
}

AppSession? staleFollowingSimpleSession({
  required AppSession session,
  required List<CliPreset> presets,
  required AgentCapabilityCatalog registry,
}) {
  if (!session.isSimple) return null;
  final identity = enrichSimpleLaunchIdentityFromPreset(
    registry: registry,
    identity: session.simpleIdentity,
    presets: presets,
  );
  if (identity.provider == session.provider &&
      identity.model == session.model &&
      identity.effort == session.effort) {
    return null;
  }
  return session.copyWith(
    provider: identity.provider,
    model: identity.model,
    effort: identity.effort,
  );
}

AppSession? staleFollowingTeamSession({
  required AppSession session,
  required String memberId,
  required List<CliPreset> presets,
  AgentId? lockedCli,
}) {
  if (session.isSimple) return null;
  final id = memberId.trim();
  if (id.isEmpty) return null;
  final existing = session.continueOverrides.memberOverrides[id];
  final presetId = existing?.presetId?.trim() ?? '';
  if (existing == null || presetId.isEmpty) return null;
  final preset = presetById(presetId, presets);
  if (preset == null) return null;
  if (lockedCli != null && preset.cli != lockedCli) return null;

  final provider = preset.provider.trim();
  final model = preset.model.trim();
  final effort = preset.effort.trim();
  if ((existing.provider ?? '') == provider &&
      (existing.model ?? '') == model &&
      (existing.effort ?? '') == effort) {
    return null;
  }

  final members = Map<String, SessionMemberContinueOverride>.from(
    session.continueOverrides.memberOverrides,
  );
  members[id] = existing.copyWith(
    provider: provider,
    model: model,
    effort: effort.isEmpty ? null : effort,
  );
  return session.copyWith(
    continueOverrides: session.continueOverrides.copyWith(
      memberOverrides: members,
    ),
  );
}
