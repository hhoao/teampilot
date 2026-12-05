import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/services/hook/hook_event_capability.dart';
import 'package:teampilot/services/resource/providers/runtime_event_hook_contribution_provider.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  setUp(() => AgentCatalog.instance.configureForTestWithNoopPorts());
  const writer = CodexHookWriter();
  const ctx = HookRenderContext(
    hooksDir: '/s/hooks',
    runner: null,
    glueBuilder: GlueScriptBuilder(),
  );

  test('agent-status managed entries render command-hook forward scripts', () {
    const endpoint = MemberAgentStatusEndpoint(
      url: 'http://127.0.0.1:1/agent-status',
      token: 't',
      sessionId: 's',
    );
    final entries = [
      ..._runtimeHooks(endpoint),
      HookEntry(
        id: 'h1',
        source: HookSource.userLibrary,
        event: HookEvent.stop,
        action: CommandHookAction.raw('echo done'),
      ),
    ];
    final result = writer.render(entries: entries, ctx: ctx);
    expect(result.warnings, isEmpty);
    final toml = result.configFragments['config.toml']! as String;
    expect(toml, contains('[[hooks.Stop]]'));
    // codex 只支持 command/prompt/agent 三类 hook；http 必须渲染为 command 转发。
    expect(toml, isNot(contains('type = "http"')));
    expect(toml, contains('type = "command"'));
    // URL 身份 + 请求头移入转发脚本，TOML 只指向脚本路径。
    final preToolUseScript = result.scripts.singleWhere(
      (s) =>
          s.fileName ==
          'teampilot-http-teampilot-runtime-event-preToolUse'
              '-preToolUse.sh',
    );
    expect(preToolUseScript.content, contains('?event=PreToolUse'));
    expect(preToolUseScript.content, contains('-H \'X-Member: m1\''));
    expect(preToolUseScript.content, contains('-H \'X-Session: s\''));
    expect(preToolUseScript.content, contains('-H \'X-Bus-Token: t\''));
    final stopScript = result.scripts.singleWhere(
      (s) =>
          s.fileName == 'teampilot-http-teampilot-runtime-event-stop-stop.sh',
    );
    expect(stopScript.content, contains('?event=Stop'));
    expect(stopScript.content, contains('>/dev/null'));
    // PreToolUse keeps the 1-day AskUserQuestion hold; other events 5s.
    final preToolUseBlock = toml.split('[[hooks.PreToolUse]]')[1];
    expect(preToolUseBlock, contains('timeout = 86400'));
    expect(preToolUseBlock, contains('matcher = "*"'));
    expect(
      preToolUseBlock,
      contains(
        '/teampilot-http-teampilot-runtime-event-preToolUse-preToolUse.sh',
      ),
    );
    final stopBlock = toml.split('[[hooks.Stop]]')[1];
    expect(stopBlock, contains('timeout = 5'));
    expect(stopBlock, isNot(contains('?event=')));
    expect(stopBlock, isNot(contains('matcher')));
    // The 4 matcher-capable events (PermissionRequest/PreToolUse/PostToolUse/
    // PostToolUseFailure) render `matcher = "*"`; Stop has no matcher.
    expect('matcher = "*"'.allMatches(toml).length, 4);
  });

  test('codex renders subagent lifecycle agent-status hooks', () async {
    const endpoint = MemberAgentStatusEndpoint(
      url: 'http://127.0.0.1:1/agent-status',
      token: 't',
      sessionId: 's',
    );
    // Full assembly chain so the capability-matrix gate cannot silently drop
    // the lifecycle entries before the writer sees them.
    final assembled = await const HookAssembler().assemble(
      context: HookProviderContext(cli: const AgentId('codex')),
      providers: [
        RuntimeEventHookContributionProvider(
          registry: AgentCatalog.instance,
          endpoint: endpoint,
          memberId: 'm1',
        ),
      ],
    );
    expect(
      assembled.entries.map((e) => e.event),
      containsAll(const [HookEvent.subagentStart, HookEvent.subagentStop]),
    );
    final result = writer.render(entries: assembled.entries, ctx: ctx);
    expect(result.warnings, isEmpty);
    final toml = result.configFragments['config.toml']! as String;
    expect(toml, contains('[[hooks.SubagentStart]]'));
    expect(toml, contains('[[hooks.SubagentStop]]'));
  });

  test('bus-idle managed entries render response-to-stdout stop script', () {
    final completer = HookSeatContextCompleter();
    final idle = MemberBusIdleEndpoint(
      url: 'http://127.0.0.1:1/idle',
      token: 't',
    );
    final entries = completer.busIdleHooks(idle: idle, memberId: 'm1');
    final result = writer.render(entries: entries, ctx: ctx);
    expect(result.warnings, isEmpty);
    final toml = result.configFragments['config.toml']! as String;
    expect(toml, isNot(contains('type = "http"')));
    expect(toml, contains('[[hooks.Stop]]'));
    expect(toml, contains('[[hooks.StopFailure]]'));
    final script = result.scripts.singleWhere(
      (s) => s.fileName == 'teampilot-http-teampilot-bus-idle-stop-stop.sh',
    );
    // blockOnDecision: POST 响应 (followup/decision) 透传 stdout，不转发 stdin。
    expect(script.content, contains("'http://127.0.0.1:1/idle'"));
    expect(script.content, isNot(contains('\$payload')));
    expect(script.content, isNot(contains('>/dev/null')));
  });

  test('http entry command wrapped by runner when runner set', () {
    const runner = HostScriptRunner(
      HostExecutionEnvironment(
        dialect: HostScriptDialect.bash,
        isWindowsHost: false,
        storageMode: StorageBackendMode.native,
      ),
    );
    const runnerCtx = HookRenderContext(
      hooksDir: '/s/hooks',
      runner: runner,
      glueBuilder: GlueScriptBuilder(),
    );
    const endpoint = MemberAgentStatusEndpoint(url: 'http://127.0.0.1:9/a');
    final entries = _runtimeHooks(endpoint);
    final result = writer.render(entries: entries, ctx: runnerCtx);
    final toml = result.configFragments['config.toml']! as String;
    // Schema gate: everything the writer renders must be loadable by codex —
    // any unsupported hook `type` (e.g. native `http`) fails here.
    expect(CodexTomlParser.invalidHookTypes(toml), isEmpty);
    expect(
      toml,
      contains(
        'command = "bash \\"/s/hooks/'
        'teampilot-http-teampilot-runtime-event-preToolUse-preToolUse.sh\\""',
      ),
    );
  });
}

List<HookEntry> _runtimeHooks(MemberAgentStatusEndpoint endpoint) =>
    AgentCatalog.instance
        .capability<RuntimeEventCapability>(const AgentId('codex'))!
        .managedHookEntries(
          RuntimeEventHookContext(
            endpoint: endpoint,
            memberId: 'm1',
            hookSupport: HookEventCapability.supportFor(
              const AgentId('codex'),
              registry: AgentCatalog.instance,
            ),
          ),
        );
