import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/models/agent_identity.dart';
import '../../../../models/hook_entry.dart';
import '../../../../models/hook_event.dart';
import 'package:teampilot/services/cli/registry/capabilities/hook_event_capability.dart';
import '../../registry/capabilities/hook_capability.dart';
import '../../registry/config_profile/claude_family_hook_writer.dart';
import '../qoder_flavor.dart';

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
  });

  final String denyReason;
  final QoderFlavor flavor;

  ClaudeFamilyHookWriter get _delegate => ClaudeFamilyHookWriter(
    denyReason: denyReason,
    hookSupport: qoderHookSupport,
  );

  @override
  String? nativeEvent(HookEvent event) =>
      HookEventCapability.nativeEvent(event, flavor.cli.agentId);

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
