import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'qoder_flavor.dart';

/// Qoder hook renderer.
///
/// The CLI reads Claude Code's `settings.json` `hooks` dialect (identical
/// event names, matcher + command/http entries), so rendering reuses
/// [ClaudeFamilyHookWriter]. [nativeEvent] still goes through the shared
/// matrix so UI support badges stay capability-driven.
final class QoderHookWriter
    with BusProtocolHookDefaults
    implements HookCapability {
  const QoderHookWriter({
    this.denyReason = 'TeamPilot hook policy',
    this.flavor = QoderFlavor.global,
    required this.hookSupport,
  });

  final String denyReason;
  final QoderFlavor flavor;

  /// The flavor's hook table (qoder vs qoder-cn); the host picks it.
  final HookSupportCapability hookSupport;

  ClaudeFamilyHookWriter get _delegate => ClaudeFamilyHookWriter(
    denyReason: denyReason,
    hookSupport: hookSupport,
  );

  @override
  String? nativeEvent(HookEvent event) =>
      hookSupport.support(event).nativeEvent;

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
