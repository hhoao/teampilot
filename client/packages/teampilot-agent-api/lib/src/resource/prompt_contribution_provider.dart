import 'package:teampilot_common/agent_id.dart';
import 'dart:async';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../prompt/workspace_base_info_inputs.dart';
import '../launch/config_profile_scope.dart';
import 'prompt_document.dart';

/// Focused inputs needed by prompt providers.
class PromptProviderContext {
  PromptProviderContext({
    required this.cli,
    this.scope,
    this.member,
    this.forceTeamLeadDelegateMode = false,
    this.mixed = false,
    this.pushDelivery = false,
    Iterable<String> additionalDirectories = const [],
    this.memberHome,
    this.sourceId,
    this.workspaceBaseInfo = WorkspaceBaseInfoPromptInputs.empty,
  }) : additionalDirectories = List.unmodifiable(additionalDirectories);

  final AgentId cli;
  final LaunchProfileScope? scope;
  final TeamMemberConfig? member;
  final bool forceTeamLeadDelegateMode;
  final bool mixed;
  final bool pushDelivery;
  final List<String> additionalDirectories;
  final String? memberHome;
  final String? sourceId;
  final WorkspaceBaseInfoPromptInputs workspaceBaseInfo;
}

/// Supplies prompt contributions without writing target configuration.
abstract interface class PromptContributionProvider {
  String get providerId;

  FutureOr<Iterable<PromptContribution>> provide(PromptProviderContext context);
}
