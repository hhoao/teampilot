import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// 归一化事件查询：通过 registry 的 [HookSupportCapability] 解析，宿主不再持有
/// 「所有 CLI × 所有事件」的静态矩阵（Spec 10.3）。
abstract final class HookEventCapability {
  HookEventCapability._();

  static HookCliSupport support(
    HookEvent event,
    AgentId cli, {
    required AgentCapabilityCatalog registry,
  }) {
    final declared = registry.capability<HookSupportCapability>(cli);
    if (declared != null) return declared.support(event);
    final hook = registry.capability<HookCapability>(cli);
    if (hook == null) return const HookCliSupport(supported: false);
    return HookCliSupport(
      supported: hook.supportsEvent(event),
      nativeEvent: hook.nativeEvent(event),
    );
  }

  static bool supports(
    HookEvent event,
    AgentId cli, {
    required AgentCapabilityCatalog registry,
  }) => support(event, cli, registry: registry).supported;

  static String? nativeEvent(
    HookEvent event,
    AgentId cli, {
    required AgentCapabilityCatalog registry,
  }) => support(event, cli, registry: registry).nativeEvent;

  /// The agent's full hook table (empty when the identity has no support).
  static HookSupportCapability supportFor(
    AgentId cli, {
    required AgentCapabilityCatalog registry,
  }) {
    final declared = registry.capability<HookSupportCapability>(cli);
    if (declared != null) return declared;
    final hook = registry.capability<HookCapability>(cli);
    if (hook == null) return const HookSupportCapability({});
    return HookSupportCapability({
      for (final event in HookEvent.values)
        event: HookCliSupport(
          supported: hook.supportsEvent(event),
          nativeEvent: hook.nativeEvent(event),
        ),
    });
  }
}
