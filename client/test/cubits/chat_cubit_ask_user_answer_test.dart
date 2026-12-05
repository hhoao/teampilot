import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:flutter_alacritty/flutter_alacritty.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/agent_attention_cubit.dart';
import 'package:teampilot/services/chat/session/chat_tab.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/services/chat/runtime/pty/terminal_activity_tracker.dart';
import 'package:teampilot/services/chat/conversation/approvals/ask_user_question_answer_service.dart';
import 'package:teampilot/services/chat/runtime/pty/terminal_launch_controller.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';

import '../support/post_frame_test_harness.dart';
import '../support/rust_lib_test_init.dart';
import '../support/in_memory_filesystem.dart';
import '../support/test_agent_catalog.dart';

class _FakeShell extends TerminalSession {
  _FakeShell({required this.connected})
    : super(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executable: 'unused',
        validateLaunch: false,
        parseExecutable: false,
        launchController: TerminalLaunchController(
          engine: TerminalEngine(config: TerminalConfig.defaults()),
          activityTracker: TerminalActivityTracker(),
          startupDeadline: const Duration(seconds: 5),
          confirmFallback: const Duration(milliseconds: 50),
          validateLaunch: false,
          cliName: () => 'CLI',
        ),
        fs: InMemoryFilesystem(),
      );

  final bool connected;

  @override
  bool get isConnected => connected;
}

class _StubTool implements TestCliTool {
  _StubTool({required this.id, required this.chatCap});

  @override
  final AgentId id;

  final ChatInteractionCapability chatCap;

  @override
  Iterable<AgentCapability> get capabilities => [chatCap];

  @override
  bool get isLaunchSupported => false;
}

AgentCapabilityCatalog _ptyRegistry() {
  final registry = TestAgentCatalog();
  registry.register(
    _StubTool(
      id: const AgentId('claude'),
      chatCap: const ClaudeChatInteraction(),
    ),
  );
  return registry;
}

AgentCapabilityCatalog _opencodeRegistry() {
  final registry = TestAgentCatalog();
  registry.register(
    _StubTool(
      id: const AgentId('opencode'),
      chatCap: const OpencodeChatInteraction(),
    ),
  );
  return registry;
}

void main() {
  setUpAll(initRustLibForTests);
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  group('ChatCubit ask-user answer optimistic dismiss', () {
    late AgentAttentionCubit attention;
    late AskUserAnswerPendingStore store;

    setUp(() {
      attention = AgentAttentionCubit(pruneInterval: null);
      store = AskUserAnswerPendingStore();
    });

    tearDown(() async {
      await attention.close();
    });

    ChatCubit buildCubit({
      required AskUserQuestionAnswerService answerService,
    }) {
      return ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => '/bin/true',
        automationRepository: testAutomationRepository(),
        agentAttentionCubit: attention,
        askUserAnswerPendingStore: store,
        askUserQuestionAnswerService: answerService,
        storage: testHomeStorage,
      );
    }

    void seedWaitingTab(ChatCubit cubit, {required String sessionId}) {
      final tab = ChatTab(
        info: ChatTabInfo(id: sessionId, title: sessionId, subtitle: ''),
        cliTeamName: sessionId,
        selectedMemberId: sessionId,
      );
      cubit.tabStore.registerSession(tab);
      cubit.refreshActiveWorkspaceTabs();
      attention.applyEvent(
        sessionId: sessionId,
        memberId: sessionId,
        event: const AgentStatusEvent(
          state: AgentSeatAttention.waiting,
          askRequestId: 'ask-req-1',
          toolName: 'AskUserQuestion',
        ),
        skipPermissions: false,
      );
    }

    test('AskUserAnswerOk marks attention answered', () async {
      final writes = <String>[];
      final answerService = AskUserQuestionAnswerService(
        writePty: (_, text) => writes.add(text),
        delay: (_) async {},
        registry: _ptyRegistry().executionCapabilities,
        store: store,
      );
      final cubit = buildCubit(answerService: answerService);
      addTearDown(cubit.close);

      const sessionId = 'sess-ok';
      seedWaitingTab(cubit, sessionId: sessionId);
      cubit.tabStore
          .getOpenTabBySessionId(sessionId)!
          .attachShell(sessionId, _FakeShell(connected: true));

      final result = await cubit.answerAskUserQuestion(
        sessionId: sessionId,
        memberId: sessionId,
        optionIndex: 0,
      );

      expect(result, isA<AskUserAnswerOk>());
      final entry = attention.state.entryFor(
        sessionId: sessionId,
        memberId: sessionId,
      );
      expect(entry?.attention, AgentSeatAttention.working);
      expect(entry?.dismissedAskRequestId, 'ask-req-1');
      expect(writes, ['1', '\r']);
    });

    test('AskUserAnswerFailed does not mark answered', () async {
      final writes = <String>[];
      final answerService = AskUserQuestionAnswerService(
        writePty: (_, text) => writes.add(text),
        delay: (_) async {},
        registry: _ptyRegistry().executionCapabilities,
        store: store,
      );
      final cubit = buildCubit(answerService: answerService);
      addTearDown(cubit.close);

      const sessionId = 'sess-fail';
      seedWaitingTab(cubit, sessionId: sessionId);
      // No shell → facade returns terminal_disconnected.

      final result = await cubit.answerAskUserQuestion(
        sessionId: sessionId,
        memberId: sessionId,
        optionIndex: 0,
      );

      expect(result, isA<AskUserAnswerFailed>());
      expect((result as AskUserAnswerFailed).reason, 'terminal_disconnected');
      final entry = attention.state.entryFor(
        sessionId: sessionId,
        memberId: sessionId,
      );
      expect(entry?.attention, AgentSeatAttention.waiting);
      expect(entry?.dismissedAskRequestId, isNull);
      expect(writes, isEmpty);
    });

    test('cancel AskUserAnswerOk also marks answered', () async {
      final writes = <String>[];
      final answerService = AskUserQuestionAnswerService(
        writePty: (_, text) => writes.add(text),
        delay: (_) async {},
        registry: _ptyRegistry().executionCapabilities,
        store: store,
      );
      final cubit = buildCubit(answerService: answerService);
      addTearDown(cubit.close);

      const sessionId = 'sess-cancel';
      seedWaitingTab(cubit, sessionId: sessionId);
      cubit.tabStore
          .getOpenTabBySessionId(sessionId)!
          .attachShell(sessionId, _FakeShell(connected: true));

      final result = await cubit.cancelAskUserQuestion(
        sessionId: sessionId,
        memberId: sessionId,
      );

      expect(result, isA<AskUserAnswerOk>());
      final entry = attention.state.entryFor(
        sessionId: sessionId,
        memberId: sessionId,
      );
      expect(entry?.attention, AgentSeatAttention.working);
      expect(entry?.dismissedAskRequestId, 'ask-req-1');
      expect(writes, ['\x1b']);
    });
  });

  group('ChatCubit permission reply', () {
    late AgentAttentionCubit attention;
    late AskUserAnswerPendingStore store;

    setUp(() {
      attention = AgentAttentionCubit(pruneInterval: null);
      store = AskUserAnswerPendingStore();
    });

    tearDown(() async {
      await attention.close();
    });

    ChatCubit buildCubit({
      required AskUserQuestionAnswerService answerService,
    }) {
      return ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => '/bin/true',
        automationRepository: testAutomationRepository(),
        agentAttentionCubit: attention,
        askUserAnswerPendingStore: store,
        askUserQuestionAnswerService: answerService,
        storage: testHomeStorage,
      );
    }

    void seedWaitingPermissionTab(
      ChatCubit cubit, {
      required String sessionId,
    }) {
      final tab =
          ChatTab(
              info: ChatTabInfo(id: sessionId, title: sessionId, subtitle: ''),
              cliTeamName: sessionId,
              selectedMemberId: sessionId,
              workspaceId: 'workspace-1',
            )
            ..persistedSession = AppSession(
              sessionId: sessionId,
              workspaceId: 'workspace-1',
              cli: AgentId('opencode'),
              createdAt: 0,
            );
      cubit.tabStore.registerSession(tab);
      cubit.refreshActiveWorkspaceTabs();
      attention.applyEvent(
        sessionId: sessionId,
        memberId: sessionId,
        event: const AgentStatusEvent(
          state: AgentSeatAttention.waiting,
          hookEventName: 'permission.asked',
          askRequestId: 'perm-1',
          permissionRequest: AgentPermissionRequest(
            id: 'perm-1',
            description: 'Run `npm install`',
          ),
        ),
        skipPermissions: false,
      );
    }

    test(
      'answerPermissionRequest ok stores reply and marks answered',
      () async {
        final answerService = AskUserQuestionAnswerService(
          registry: _opencodeRegistry().executionCapabilities,
          store: store,
        );
        final cubit = buildCubit(answerService: answerService);
        addTearDown(cubit.close);

        const sessionId = 'sess-perm';
        seedWaitingPermissionTab(cubit, sessionId: sessionId);

        final result = await cubit.answerPermissionRequest(
          sessionId: sessionId,
          memberId: sessionId,
          kind: AgentPermissionReplyKind.always,
        );

        expect(result, isA<AskUserAnswerOk>());
        final taken = store.take(
          sessionId: sessionId,
          memberId: sessionId,
          requestId: 'perm-1',
        );
        expect(taken, isNotNull);
        expect(taken!.permissionReply, 'always');
        final entry = attention.state.entryFor(
          sessionId: sessionId,
          memberId: sessionId,
        );
        expect(entry?.attention, AgentSeatAttention.working);
        expect(entry?.dismissedAskRequestId, 'perm-1');
      },
    );

    test('answerPermissionRequest failed does not mark answered', () async {
      // Claude registry → pluginSdkReply capability absent → unsupported.
      final answerService = AskUserQuestionAnswerService(
        registry: _ptyRegistry().executionCapabilities,
        store: store,
      );
      final cubit = buildCubit(answerService: answerService);
      addTearDown(cubit.close);

      const sessionId = 'sess-perm-fail';
      seedWaitingPermissionTab(cubit, sessionId: sessionId);

      final result = await cubit.answerPermissionRequest(
        sessionId: sessionId,
        memberId: sessionId,
        kind: AgentPermissionReplyKind.allowOnce,
      );

      expect(result, isA<AskUserAnswerFailed>());
      expect((result as AskUserAnswerFailed).reason, 'unsupported');
      final entry = attention.state.entryFor(
        sessionId: sessionId,
        memberId: sessionId,
      );
      expect(entry?.attention, AgentSeatAttention.waiting);
      expect(entry?.dismissedAskRequestId, isNull);
      expect(
        store.take(
          sessionId: sessionId,
          memberId: sessionId,
          requestId: 'perm-1',
        ),
        isNull,
      );
    });
  });
}
