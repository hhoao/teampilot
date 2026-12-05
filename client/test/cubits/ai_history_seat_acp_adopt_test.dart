import 'dart:convert';

import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/ai_history_seat.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_launch_context.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/acp/acp_chat_transcript_replay.dart';
import 'package:teampilot/services/chat/conversation/history/ai_history_loader.dart';
import 'package:teampilot/services/chat/conversation/history/session_history_pagination.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/runtime_context.dart';
import 'package:teampilot_common/agent_id.dart';

import '../support/fake_ai_history_registry.dart';
import '../support/post_frame_test_harness.dart';

class _EmptyAdapter implements AiTranscriptAdapter {
  const _EmptyAdapter();

  @override
  String get id => 'claude';

  @override
  Future<List<AiMessage>> parse(AiTranscriptBundle bundle) async => const [];
}

class _StaticSideResolver implements SubagentSideResolver {
  const _StaticSideResolver();

  @override
  Future<SubagentSideResolveResult?> resolve({
    required AiToolCallPart part,
    required SessionHistoryContext ctx,
    required SubagentSideHandle? parentHandle,
    required String? rootTranscriptPath,
    DateTime? toolCallAt,
  }) async => SubagentSideResolveResult(
    messages: const [
      AiMessage(
        id: 'child-a1',
        role: AiRole.assistant,
        parts: [AiTextPart(text: 'child done')],
      ),
    ],
    handle: const SubagentFileHandle('/side/child-1.jsonl'),
  );

  @override
  Future<String?> fingerprint({
    required SessionHistoryContext ctx,
    required String? rootTranscriptPath,
  }) async => null;
}

void main() {
  late AiHistorySeat seat;

  List<AiMessage> nMessages(int count) => [
    for (var i = 0; i < count; i++)
      AiMessage(
        id: 'm-$i',
        role: AiRole.user,
        parts: [AiTextPart(text: 'msg-$i')],
      ),
  ];

  setUp(() {
    setUpTestAppStorage();
    final fs = LocalFilesystem();
    seat = AiHistorySeat(
      loader: AiHistoryLoader(
        resolveWorkContext: (_, {String? memberId}) async => RuntimeContext(
          target: RuntimeTarget.local(),
          filesystem: fs,
          home: '/tmp/acp-adopt',
          cwd: '/tmp/acp-adopt',
          appDataRoot: '/tmp/acp-adopt',
          paths: AppPaths('/tmp/acp-adopt'),
        ),
        registry: fakeAiHistoryRegistry(
          cli: const AgentId('claude'),
          adapter: const _EmptyAdapter(),
        ),
      ),
    );
  });

  tearDown(() async {
    await seat.close();
    tearDownTestAppStorage();
  });

  test(
    're-binding the same ACP context keeps a materialized subagent preview',
    () async {
      final fs = LocalFilesystem();
      final externalSeat = AiHistorySeat(
        loader: AiHistoryLoader(
          resolveWorkContext: (_, {String? memberId}) async => RuntimeContext(
            target: RuntimeTarget.local(),
            filesystem: fs,
            home: '/tmp/acp-adopt',
            cwd: '/tmp/acp-adopt',
            appDataRoot: '/tmp/acp-adopt',
            paths: AppPaths('/tmp/acp-adopt'),
          ),
          registry: fakeAiHistoryRegistry(
            cli: const AgentId('claude'),
            adapter: const _EmptyAdapter(),
            subagentSideResolver: const _StaticSideResolver(),
            subagentToolNames: const {'task'},
          ),
        ),
      );
      addTearDown(externalSeat.close);
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'ws-1',
        folders: const [],
        cli: const AgentId('claude'),
        createdAt: 1,
      );
      final launchContext = WorkspaceLaunchContext(
        session: session,
        workspace: Workspace(workspaceId: 'ws-1', createdAt: 0),
        usesPosixPaths: true,
      );
      final transcript = [
        AiMessage(
          id: 'a1',
          role: AiRole.assistant,
          parts: [
            AiToolCallPart(
              toolCallId: 'task-1',
              toolName: 'Task',
              subagentSessionId: 'child-1',
            ),
          ],
        ),
      ];
      externalSeat.bindExternalContext(
        session: session,
        memberId: '',
        launchContext: launchContext,
        workingDirectory: '/work',
      );
      externalSeat.adoptExternalMessages(transcript);
      await externalSeat.loadSubagentAttachment('task-1');
      final epoch = externalSeat.state.subagentAttachmentEpoch;
      expect(externalSeat.subagentAttachments['task-1'], isNotNull);

      // An externally adopted seat publishes an empty `state.sessionId`, so
      // every ACP stream tick re-binds the same session. That must not look
      // like a seat switch: wiping the index closed an open preview and
      // snapped the chat back to the parent.
      externalSeat.bindExternalContext(
        session: session,
        memberId: '',
        launchContext: launchContext,
        workingDirectory: '/work',
      );
      externalSeat.adoptExternalMessages(transcript);

      expect(externalSeat.subagentAttachments['task-1'], isNotNull);
      expect(externalSeat.state.subagentAttachmentEpoch, epoch);
    },
  );

  test(
    'bound ACP context resolves a child attachment without PTY load',
    () async {
      final fs = LocalFilesystem();
      final externalSeat = AiHistorySeat(
        loader: AiHistoryLoader(
          resolveWorkContext: (_, {String? memberId}) async => RuntimeContext(
            target: RuntimeTarget.local(),
            filesystem: fs,
            home: '/tmp/acp-adopt',
            cwd: '/tmp/acp-adopt',
            appDataRoot: '/tmp/acp-adopt',
            paths: AppPaths('/tmp/acp-adopt'),
          ),
          registry: fakeAiHistoryRegistry(
            cli: const AgentId('claude'),
            adapter: const _EmptyAdapter(),
            subagentSideResolver: const _StaticSideResolver(),
            subagentToolNames: const {'task'},
          ),
        ),
      );
      addTearDown(externalSeat.close);
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'ws-1',
        folders: const [],
        cli: const AgentId('claude'),
        createdAt: 1,
      );
      final launchContext = WorkspaceLaunchContext(
        session: session,
        workspace: Workspace(workspaceId: 'ws-1', createdAt: 0),
        usesPosixPaths: true,
      );
      externalSeat.bindExternalContext(
        session: session,
        memberId: '',
        launchContext: launchContext,
        workingDirectory: '/work',
      );
      externalSeat.adoptExternalMessages(const [
        AiMessage(
          id: 'a1',
          role: AiRole.assistant,
          parts: [
            AiToolCallPart(
              toolCallId: 'task-1',
              toolName: 'Task',
              subagentSessionId: 'child-1',
            ),
          ],
        ),
      ]);

      final attachment = await externalSeat.loadSubagentAttachment('task-1');

      expect(attachment, isNotNull);
      expect(attachment!.source, AiSubagentAttachmentSource.sideTranscript);
      expect(attachment.messages.single.id, 'child-a1');
    },
  );

  test('first adopt after loading windows to the latest 30 turns', () {
    seat.markExternalLoading();
    seat.adoptExternalMessages(nMessages(35));
    expect(seat.state.status, AiHistoryViewStatus.ready);
    expect(seat.loadedMessages, hasLength(35));
    expect(seat.runtime.messages, hasLength(kSessionHistoryInitialTurns));
    expect(seat.runtime.messages.first.id, 'm-5');
    expect(seat.runtime.messages.last.id, 'm-34');
    expect(seat.state.hasOlder, isTrue);
    expect(seat.state.totalMessageCount, 35);
  });

  test('loadOlder expands the in-memory ACP window', () async {
    seat.markExternalLoading();
    seat.adoptExternalMessages(nMessages(35));
    await seat.loadOlder();
    expect(seat.runtime.messages, hasLength(35));
    expect(seat.state.hasOlder, isFalse);
  });

  test('live adopt grows the tail without resetting the window to 30', () {
    seat.markExternalLoading();
    seat.adoptExternalMessages(nMessages(35));
    expect(seat.runtime.messages, hasLength(30));
    seat.adoptExternalMessages([
      ...nMessages(35),
      AiMessage(
        id: 'm-35',
        role: AiRole.user,
        parts: const [AiTextPart(text: 'msg-35')],
      ),
    ]);
    expect(seat.loadedMessages, hasLength(36));
    expect(seat.runtime.messages, hasLength(31));
    expect(seat.runtime.messages.last.id, 'm-35');
  });

  test(
    'adopt drops leftover pending so the cubit user is not painted twice',
    () {
      seat.enqueuePendingUser('hello from landing');
      expect(seat.runtime.messages, hasLength(1));
      expect(seat.runtime.messages.single.id, startsWith('pending:'));

      seat.adoptExternalMessages([
        AiMessage(
          id: 'acp-u-1',
          role: AiRole.user,
          parts: const [AiTextPart(text: 'hello from landing')],
        ),
      ]);

      expect(seat.runtime.messages, hasLength(1));
      expect(seat.runtime.messages.single.id, 'acp-u-1');
    },
  );

  test(
    'speculative snapshot keeps the optimistic overlay until the hydrated publish',
    () {
      seat.markExternalLoading();
      final oldTranscript = [
        const AiMessage(
          id: 'u0',
          role: AiRole.user,
          parts: [AiTextPart(text: 'earlier question')],
        ),
        const AiMessage(
          id: 'a0',
          role: AiRole.assistant,
          parts: [AiTextPart(text: 'earlier answer')],
        ),
      ];
      seat.adoptExternalMessages(oldTranscript);

      // Lazy attach seeds the bubble before the runtime owns the turn.
      seat.enqueuePendingUser('提交了吗');
      expect(seat.runtime.messages, hasLength(3));
      expect(seat.runtime.messages.last.id, startsWith('pending:'));

      // A stale snapshot re-publishing the OLD transcript must not drop it.
      seat.adoptExternalMessages(oldTranscript, dropPendings: false);
      expect(seat.runtime.messages, hasLength(3));
      expect(seat.runtime.messages.last.id, startsWith('pending:'));

      // The hydrated publish carries the real user turn and is the single
      // point that drops the overlay — no duplicate and no flicker gap.
      seat.adoptExternalMessages([
        ...oldTranscript,
        const AiMessage(
          id: 'acp-u-1',
          role: AiRole.user,
          parts: [AiTextPart(text: '提交了吗')],
        ),
      ], dropPendings: true);
      expect(seat.runtime.messages, hasLength(3));
      expect(seat.runtime.messages.last.id, 'acp-u-1');
      expect(
        seat.runtime.messages.where((m) => m.id.startsWith('pending:')),
        isEmpty,
      );
    },
  );

  test('speculative cold snapshot keeps the overlay on a brand-new seat', () {
    seat.enqueuePendingUser('first message');
    expect(seat.runtime.messages.single.id, startsWith('pending:'));

    // Empty speculative snapshots during lazy attach must not clear it.
    seat.adoptExternalMessages(const <AiMessage>[], dropPendings: false);
    expect(seat.runtime.messages.single.id, startsWith('pending:'));

    seat.adoptExternalMessages(const [
      AiMessage(
        id: 'acp-u-1',
        role: AiRole.user,
        parts: [AiTextPart(text: 'first message')],
      ),
    ], dropPendings: true);
    expect(seat.runtime.messages.single.id, 'acp-u-1');
  });

  test(
    'speculative snapshot drops the overlay only when a NEW real user turn confirms it',
    () {
      seat.markExternalLoading();
      const existing = [
        AiMessage(
          id: 'u1',
          role: AiRole.user,
          parts: [AiTextPart(text: 'hello')],
        ),
      ];
      seat.adoptExternalMessages(existing);

      // A second send that repeats the earlier turn's text.
      seat.enqueuePendingUser('hello');
      expect(seat.runtime.messages, hasLength(2));
      expect(seat.runtime.messages.last.id, startsWith('pending:'));

      // Re-publishing the OLD turn (same id) is the stale-snapshot case: it
      // must NOT be read as confirmation, or the second send loses its bubble.
      seat.adoptExternalMessages(existing, dropPendings: false);
      expect(seat.runtime.messages, hasLength(2));
      expect(seat.runtime.messages.last.id, startsWith('pending:'));

      // A genuinely NEW real turn (new id) whose text wraps the typed prompt
      // confirms this send: drop the overlay, no duplicate and no flicker gap.
      seat.adoptExternalMessages([
        ...existing,
        const AiMessage(
          id: 'acp-u-2',
          role: AiRole.user,
          parts: [AiTextPart(text: 'Prompt received: hello')],
        ),
      ], dropPendings: false);
      expect(seat.runtime.messages, hasLength(2));
      expect(seat.runtime.messages.last.id, 'acp-u-2');
      expect(
        seat.runtime.messages.where((m) => m.id.startsWith('pending:')),
        isEmpty,
      );
    },
  );

  test(
    'live adopt with the same length keeps the window and updates the tip',
    () {
      seat.markExternalLoading();
      final first = [
        AiMessage(
          id: 'u1',
          role: AiRole.user,
          parts: const [AiTextPart(text: 'hi')],
        ),
        AiMessage(
          id: 'a1',
          role: AiRole.assistant,
          parts: const [AiTextPart(text: 'Hel')],
        ),
      ];
      seat.adoptExternalMessages(first);
      seat.setAwaitingAssistant(true);
      seat.adoptExternalMessages([
        first[0],
        AiMessage(
          id: 'a1',
          role: AiRole.assistant,
          parts: const [AiTextPart(text: 'Hello')],
        ),
      ]);
      expect(seat.runtime.messages, hasLength(2));
      expect(
        (seat.runtime.messages.last.parts.single as AiTextPart).text,
        'Hello',
      );
    },
  );

  test('re-adopting an unchanged transcript does not emit', () async {
    seat.markExternalLoading();
    seat.adoptExternalMessages(nMessages(4));
    var emissions = 0;
    final sub = seat.stream.listen((_) => emissions++);
    addTearDown(sub.cancel);

    // The poll re-parses the file, so equal content arrives as new instances.
    seat.adoptExternalMessages(nMessages(4));
    await Future<void>.delayed(Duration.zero);
    expect(emissions, 0);

    seat.adoptExternalMessages(nMessages(5));
    await Future<void>.delayed(Duration.zero);
    expect(emissions, 1);
  });

  test('mergeExternalMessages replaces by id and appends new ids', () {
    seat.markExternalLoading();
    seat.adoptExternalMessages(nMessages(3));

    seat.mergeExternalMessages([
      const AiMessage(
        id: 'm-1',
        role: AiRole.assistant,
        parts: [AiTextPart(text: 'changed')],
      ),
      const AiMessage(
        id: 'm-3',
        role: AiRole.user,
        parts: [AiTextPart(text: 'new')],
      ),
    ]);

    final byId = {
      for (final message in seat.loadedMessages) message.id: message,
    };
    expect((byId['m-1']!.parts.single as AiTextPart).text, 'changed');
    expect((byId['m-3']!.parts.single as AiTextPart).text, 'new');
    expect(seat.loadedMessages, hasLength(4));
  });

  test('applyExternalTranscriptDelta updates and drops by record id', () {
    seat.markExternalLoading();
    final user = const AiMessage(
      id: 'u1',
      role: AiRole.user,
      parts: [AiTextPart(text: 'hi')],
    );
    final gone = const AiMessage(
      id: 'a-old',
      role: AiRole.assistant,
      parts: [AiTextPart(text: 'old')],
    );
    seat.adoptExternalMessages([user, gone]);

    final assistant = const AiMessage(
      id: 'a1',
      role: AiRole.assistant,
      parts: [AiTextPart(text: 'Hello')],
    );
    final records = buildAcpChatTranscriptDelta(
      previous: [user, gone],
      next: [user, assistant],
    );
    seat.applyExternalTranscriptDelta(records!.map(jsonEncode).join('\n'));

    final byId = {
      for (final message in seat.loadedMessages) message.id: message,
    };
    expect(byId.containsKey('a-old'), isFalse);
    expect((byId['a1']!.parts.single as AiTextPart).text, 'Hello');
  });
}
