import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// 归一化事件查询：通过 registry 的 [HookSupportCapability] 解析，宿主不再持有
/// 「所有 CLI × 所有事件」的静态矩阵（Spec 10.3）。
abstract final class HookEventCapability {
  HookEventCapability._();

  static HookCliSupport support(HookEvent event, AgentIdentityRef cli) =>
      AppAgentRegistry.instance
          .capability<HookSupportCapability>(cli.value)
          ?.support(event) ??
      const HookCliSupport(supported: false);

  static bool supports(HookEvent event, AgentIdentityRef cli) =>
      support(event, cli).supported;

  static String? nativeEvent(HookEvent event, AgentIdentityRef cli) =>
      support(event, cli).nativeEvent;

  /// The agent's full hook table (empty when the identity has no support).
  static HookSupportCapability supportFor(AgentIdentityRef cli) =>
      AppAgentRegistry.instance.capability<HookSupportCapability>(cli.value) ??
      const HookSupportCapability({});
}
