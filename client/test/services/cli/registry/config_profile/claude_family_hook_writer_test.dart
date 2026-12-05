import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';

HookRenderContext bashCtx(String hooksDir) => HookRenderContext(
  hooksDir: hooksDir,
  runner: HostScriptRunner(
    const HostExecutionEnvironment(
      dialect: HostScriptDialect.bash,
      isWindowsHost: false,
      storageMode: StorageBackendMode.native,
    ),
  ),
  glueBuilder: const GlueScriptBuilder(),
);

void main() {
  setUp(() => AgentCatalog.instance.configureForTestWithNoopPorts());
  const writer = ClaudeFamilyHookWriter(hookSupport: claudeHookSupport);

  test('bus awareness sessionStart renders command glue', () {
    const worker = TeamMemberConfig(id: 'implementer', name: 'Implementer');
    final entries = const HookSeatContextCompleter().busAwarenessHooks(
      member: worker,
      hook: AgentCatalog.instance.capability<HookCapability>(
        const AgentId('claude'),
      ),
    );
    final result = writer.render(entries: entries, ctx: bashCtx('/s/hooks'));
    expect(result.warnings, isEmpty);
    final section = result.configFragments['settings.json']! as Map;
    final start = (section['hooks'] as Map)['SessionStart'] as List;
    expect(start, isNotEmpty);
    expect(
      result.scripts.any(
        (s) => s.fileName.contains('teampilot-bus-awareness-sessionStart'),
      ),
      isTrue,
    );
  });
}
