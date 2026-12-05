import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../chat_interaction.dart';

/// Hook support table used by the managed runtime-event contribution.
///
/// Mirrors `OpencodeAgentDefinition`'s inline table (the definition keeps its
/// own copy for the registry); keep them in sync.
const _opencodeHookSupport = HookSupportCapability({
  HookEvent.userPromptSubmit: HookCliSupport(
    supported: true,
    approximate: true,
    nativeEvent: 'chat.message',
  ),
  HookEvent.preToolUse: HookCliSupport(
    supported: true,
    approximate: true,
    nativeEvent: 'tool.execute.before',
  ),
  HookEvent.postToolUse: HookCliSupport(
    supported: true,
    approximate: true,
    nativeEvent: 'tool.execute.after',
  ),
  HookEvent.permissionRequest: HookCliSupport(
    supported: true,
    approximate: true,
    nativeEvent: 'permission.asked',
  ),
  HookEvent.stop: HookCliSupport(
    supported: true,
    approximate: true,
    nativeEvent: 'session.idle',
  ),
});

/// Contributes the OpenCode agent-status runtime plugin as a managed hook.
final class OpencodeRuntimeEventHookProvider
    implements HookContributionProvider {
  OpencodeRuntimeEventHookProvider({
    required this.endpoint,
    required this.memberId,
  });

  final MemberAgentStatusEndpoint endpoint;
  final String memberId;

  @override
  String get providerId => 'runtime-event';

  @override
  Iterable<HookContribution> provide(HookProviderContext context) {
    final entries = const OpencodeChatInteraction().managedHookEntries(
      RuntimeEventHookContext(
        endpoint: endpoint,
        memberId: memberId,
        hookSupport: _opencodeHookSupport,
      ),
    );
    return [
      for (final entry in entries)
        if (_supports(entry, context))
          HookContribution(
            sourceId: entry.id,
            entry: entry,
            origin: ContributionOrigin(
              providerId: providerId,
              kind: ResourceOriginKind.managed,
              sourceId: entry.id,
            ),
          ),
    ];
  }
}

bool _supports(HookEntry entry, HookProviderContext context) {
  if (!_opencodeHookSupport.support(entry.event).supported) return false;
  return entry.action is! HttpHookAction || context.supportsHttp;
}
