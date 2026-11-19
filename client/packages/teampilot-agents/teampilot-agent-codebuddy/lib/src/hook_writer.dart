import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'hook_support.dart';

/// CodeBuddy hook renderer.
///
/// The CLI reads Claude Code's `settings.json` `hooks` dialect (identical
/// event names, matcher + command/http entries), so rendering reuses
/// [ClaudeFamilyHookWriter]. [nativeEvent] still goes through the shared
/// matrix so UI support badges stay capability-driven.
final class CodebuddyHookWriter
    with BusProtocolHookDefaults
    implements HookCapability {
  const CodebuddyHookWriter({this.denyReason = 'TeamPilot hook policy'});

  final String denyReason;

  ClaudeFamilyHookWriter get _delegate => ClaudeFamilyHookWriter(
    denyReason: denyReason,
    hookSupport: codebuddyHookSupport,
  );

  @override
  String? nativeEvent(HookEvent event) =>
      codebuddyHookSupport.support(event).nativeEvent;

  @override
  bool get supportsMatcher => true;

  @override
  bool get supportsHttp => true;

  @override
  bool get supportsPolicy => true;

  @override
  bool supportsEvent(HookEvent event) => nativeEvent(event) != null;

  @override
  HookWriteResult render({
    required List<HookEntry> entries,
    required HookRenderContext ctx,
  }) => _delegate.render(entries: entries, ctx: ctx);
}
