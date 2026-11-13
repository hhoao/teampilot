import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// 归一化事件查询：通过 registry 的 [HookSupportCapability] 解析，宿主不再持有
/// 「所有 CLI × 所有事件」的静态矩阵（Spec 10.3）。
abstract final class HookEventCapability {
  HookEventCapability._();

  static HookCliSupport support(HookEvent event, CliTool cli) =>
      AppAgentRegistry.instance
          .capability<HookSupportCapability>(cli.value)
          ?.support(event) ??
      const HookCliSupport(supported: false);

  static bool supports(HookEvent event, CliTool cli) =>
      support(event, cli).supported;

  static String? nativeEvent(HookEvent event, CliTool cli) =>
      support(event, cli).nativeEvent;
}
