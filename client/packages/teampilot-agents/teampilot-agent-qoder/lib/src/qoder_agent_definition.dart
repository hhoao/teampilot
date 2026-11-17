import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'mcp.dart';
import 'session_usage.dart';

@TeampilotAgent(
  id: 'qoder',
  displayName: 'Qoder',
  icon: 'packages/teampilot_agent_qoder/assets/qoder.svg',
)
final class QoderAgentDefinition implements AgentDefinition {
  QoderAgentDefinition(this.context);

  // 10.3 capabilities will consume context.ports.
  final AgentContext context;

  @override
  AgentId get id => const AgentId('qoder');

  @override
  Iterable<AgentCapability> get capabilities => const [
    QoderSessionUsageCapability(),
    QoderMcpCapability(),
    HookSupportCapability({
      HookEvent.sessionStart: HookCliSupport(
        supported: true,
        nativeEvent: 'SessionStart',
      ),
      HookEvent.sessionEnd: HookCliSupport(
        supported: true,
        nativeEvent: 'SessionEnd',
      ),
      HookEvent.userPromptSubmit: HookCliSupport(
        supported: true,
        nativeEvent: 'UserPromptSubmit',
      ),
      HookEvent.preToolUse: HookCliSupport(
        supported: true,
        nativeEvent: 'PreToolUse',
      ),
      HookEvent.postToolUse: HookCliSupport(
        supported: true,
        nativeEvent: 'PostToolUse',
      ),
      HookEvent.postToolUseFailure: HookCliSupport(
        supported: true,
        nativeEvent: 'PostToolUseFailure',
      ),
      HookEvent.permissionRequest: HookCliSupport(
        supported: true,
        nativeEvent: 'PermissionRequest',
      ),
      HookEvent.stop: HookCliSupport(supported: true, nativeEvent: 'Stop'),
      HookEvent.stopFailure: HookCliSupport(
        supported: true,
        nativeEvent: 'StopFailure',
      ),
      HookEvent.subagentStop: HookCliSupport(
        supported: true,
        nativeEvent: 'SubagentStop',
      ),
      HookEvent.preCompact: HookCliSupport(
        supported: true,
        nativeEvent: 'PreCompact',
      ),
      HookEvent.notification: HookCliSupport(
        supported: true,
        nativeEvent: 'Notification',
      ),
    }),
    CacheLayoutCapability([]),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Qoder',
    icon: 'packages/teampilot_agent_qoder/assets/qoder.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'qoder',
    usageColor: 0xFF6B4EFF,
  );

  @override
  AgentUiFactory get ui => const _QoderUiFactory();
}

final class _QoderUiFactory implements AgentUiFactory {
  const _QoderUiFactory();

  @override
  Widget buildProviderFormSection(BuildContext context) =>
      const SizedBox.shrink();

  @override
  Future<bool> showLoginDialog(
    BuildContext context, {
    required String executable,
  }) async => false;
}
