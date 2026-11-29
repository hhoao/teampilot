import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:async';

import 'package:teampilot_common/agent_id.dart';
import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/ai_history_seat.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/failed_message_record.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/models/workspace_launch_context.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/chat/conversation/history/ai_history_loader.dart';
import 'package:teampilot/services/chat/conversation/history/ai_history_locator.dart';
import 'package:teampilot/services/chat/conversation/history/failed_message_store.dart';
import 'package:teampilot/services/chat/conversation/history/session_history_context_builder.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/runtime_context.dart';

import '../support/fake_ai_history_registry.dart';
import '../support/in_memory_filesystem.dart';
import '../support/post_frame_test_harness.dart';

/// Adapter returning whatever the mutable [messages] closure holds at parse
/// time, so tests can grow the transcript between loads.
class _HolderAdapter implements AiTranscriptAdapter {
  _HolderAdapter(this.messages);

  final List<AiMessage> Function() messages;

  @override
  String get id => 'claude';

  @override
  Future<List<AiMessage>> parse(AiTranscriptBundle bundle) async =>
      List.of(messages());
}

class _GatedAdapter implements AiTranscriptAdapter {
  _GatedAdapter(this.result);

  final Future<List<AiMessage>> result;

  @override
  String get id => 'claude';

  @override
  Future<List<AiMessage>> parse(AiTranscriptBundle bundle) => result;
}

/// Locator that hands back a canned bundle when [emitBundle] is true.
class _ScriptedLocator extends AiHistoryLocator {
  _ScriptedLocator()
    : super(registry: AgentCatalog.instance.executionCapabilities);

  bool emitBundle = false;

  @override
  Future<AiTranscriptBundle?> locate({
    required SessionHistoryContext ctx,
    required AgentId cli,
  }) async {
    if (!emitBundle) return null;
    return const AiTranscriptBundle(
      adapterId: 'claude',
      fragments: [AiTranscriptFragment(name: 'canned.jsonl', bytes: [])],
    );
  }
}

void main() {
  late _ScriptedLocator locator;
  late List<AiMessage> holderMessages;
  late String cacheToken;
  late AiHistoryLoader loader;
  late AiHistorySeat seat;

  void bumpCacheToken() => cacheToken =
      'token-${cacheToken.hashCode.abs()}-${holderMessages.length}';

  AppSession session() => AppSession(
    sessionId: 'sess-a',
    workspaceId: 'ws-1',
    folders: const [WorkspaceFolder(path: '/work/project')],
    cli: AgentId('claude'),
    createdAt: 1,
  );

  WorkspaceLaunchContext ctx(AppSession s) => WorkspaceLaunchContext(
    session: s,
    workspace: Workspace(
      workspaceId: s.workspaceId,
      folders: s.folders,
      createdAt: 0,
    ),
    usesPosixPaths: false,
  );

  List<AiMessage> messages(int count) => [
    for (var i = 0; i < count; i++)
      AiMessage(
        id: 'm-$i',
        role: AiRole.user,
        parts: [AiTextPart(text: 'msg-$i')],
      ),
  ];

  setUp(() {
    setUpTestAppStorage();
    holderMessages = const [];
    cacheToken = 'token-1';
    locator = _ScriptedLocator()..emitBundle = true;
    final fs = LocalFilesystem();
    loader = AiHistoryLoader(
      contextBuilder: SessionHistoryContextBuilder(
        registry: AgentCatalog.instance,
      ),
      resolveWorkContext: (_, {String? memberId}) async => RuntimeContext(
        target: RuntimeTarget.local(),
        filesystem: fs,
        home: '/tmp/history-seat-no-blank',
        cwd: '/tmp/history-seat-no-blank',
        appDataRoot: '/tmp/history-seat-no-blank',
        paths: AppPaths('/tmp/history-seat-no-blank'),
      ),
      locator: locator,
      registry: fakeAiHistoryRegistry(
        cli: const AgentId('claude'),
        adapter: _HolderAdapter(() => holderMessages),
      ),
      resolveCacheToken: (_) async => cacheToken,
    );
    seat = AiHistorySeat(loader: loader);
  });

  tearDown(() async {
    await seat.close();
    tearDownTestAppStorage();
  });

  test(
    're-load for the same seat keeps content and goes refreshing, never blank',
    () async {
      holderMessages = messages(2);
      await seat.load(
        session: session(),
        memberId: '',
        launchContext: ctx(session()),
      );

      expect(seat.state.status, AiHistoryViewStatus.ready);
      expect(seat.runtime.messages, hasLength(2));

      // Transcript grows; a re-load (token bump) must NOT blank the list.
      holderMessages = messages(3);
      bumpCacheToken();
      final reloading = seat.load(
        session: session(),
        memberId: '',
        launchContext: ctx(session()),
      );
      expect(
        seat.runtime.messages,
        hasLength(2),
        reason: 'no-blank: cached list survives',
      );
      expect(seat.state.status, AiHistoryViewStatus.refreshing);
      await reloading;
      expect(seat.state.status, AiHistoryViewStatus.ready);
      expect(seat.runtime.messages, hasLength(3));
    },
  );

  test('hydrates sending pending and latches awaiting', () async {
    holderMessages = messages(1);
    final current = session();
    await seat.load(
      session: current,
      memberId: '',
      launchContext: ctx(current),
    );
    final store = FailedMessageStore(
      fs: InMemoryFilesystem(),
      rootPath: '/teampilot',
    );
    final record = FailedMessageRecord(
      id: 'pending:restart',
      text: 'survives restart',
      createdAt: DateTime.utc(2026),
      status: FailedMessageStatus.sending,
    );
    await store.save(current.workspaceId, current.sessionId, record);

    await seat.hydratePendingUsers(
      store: store,
      workspaceId: current.workspaceId,
      sessionId: current.sessionId,
    );

    expect(
      seat.runtime.messages.map((message) => message.id),
      containsAll(['m-0', record.id]),
    );
    expect(seat.state.awaitingAssistant, isTrue);
    expect(
      seat.pendingDeliveryStatusFor(record.id),
      FailedMessageStatus.sending,
    );
    expect(
      (await store.load(current.workspaceId, current.sessionId)).single.status,
      FailedMessageStatus.sending,
    );
  });

  test('hydrate drops sending when transcript text matches', () async {
    holderMessages = [
      const AiMessage(
        id: 'u-match',
        role: AiRole.user,
        parts: [AiTextPart(text: 'same text')],
      ),
    ];
    final current = session();
    await seat.load(
      session: current,
      memberId: '',
      launchContext: ctx(current),
    );
    final store = FailedMessageStore(
      fs: InMemoryFilesystem(),
      rootPath: '/teampilot',
    );
    final record = FailedMessageRecord(
      id: 'pending:matched',
      text: 'same text',
      createdAt: DateTime.utc(2026),
      status: FailedMessageStatus.sending,
    );
    await store.save(current.workspaceId, current.sessionId, record);

    await seat.hydratePendingUsers(
      store: store,
      workspaceId: current.workspaceId,
      sessionId: current.sessionId,
    );

    expect(
      seat.runtime.messages.where((m) => m.id.startsWith('pending:')),
      isEmpty,
    );
    expect(await store.load(current.workspaceId, current.sessionId), isEmpty);
  });

  test('a new CLI message clears a hydrated failed pending overlay', () async {
    holderMessages = messages(1);
    final current = session();
    await seat.load(
      session: current,
      memberId: '',
      launchContext: ctx(current),
    );
    final store = FailedMessageStore(
      fs: InMemoryFilesystem(),
      rootPath: '/teampilot',
    );
    final failed = FailedMessageRecord(
      id: 'pending:failed',
      text: 'failed first',
      createdAt: DateTime.utc(2026),
      status: FailedMessageStatus.failed,
    );
    await store.save(current.workspaceId, current.sessionId, failed);
    await seat.hydratePendingUsers(
      store: store,
      workspaceId: current.workspaceId,
      sessionId: current.sessionId,
    );

    holderMessages = messages(2);
    bumpCacheToken();
    await seat.softReload();
    await Future<void>.delayed(Duration.zero);

    expect(
      seat.runtime.messages.map((message) => message.id),
      isNot(contains(failed.id)),
    );
    expect(await store.load(current.workspaceId, current.sessionId), isEmpty);
  });

  test(
    'first load with no content emits loading (initialLoading path)',
    () async {
      holderMessages = const [];
      final future = seat.load(
        session: session(),
        memberId: '',
        launchContext: ctx(session()),
      );
      expect(seat.state.status, AiHistoryViewStatus.loading);
      await future;
      expect(seat.state.status, AiHistoryViewStatus.empty);
    },
  );

  test(
    'background full index replaces the initial empty window without a wipe',
    () async {
      final parseGate = Completer<List<AiMessage>>();
      final fullMessages = messages(3);
      final current = session();
      final fs = LocalFilesystem();
      await seat.close();
      loader = AiHistoryLoader(
        contextBuilder: SessionHistoryContextBuilder(
          registry: AgentCatalog.instance,
        ),
        resolveWorkContext: (_, {String? memberId}) async => RuntimeContext(
          target: RuntimeTarget.local(),
          filesystem: fs,
          home: '/tmp/history-seat-no-blank',
          cwd: '/tmp/history-seat-no-blank',
          appDataRoot: '/tmp/history-seat-no-blank',
          paths: AppPaths('/tmp/history-seat-no-blank'),
        ),
        locator: locator,
        registry: fakeAiHistoryRegistry(
          cli: const AgentId('claude'),
          adapter: _GatedAdapter(parseGate.future),
          pageReader: _NullPageReader(),
        ),
        resolveCacheToken: (_) async => cacheToken,
      );
      seat = AiHistorySeat(loader: loader);

      await seat.load(
        session: current,
        memberId: '',
        launchContext: ctx(current),
        force: true,
      );
      expect(seat.runtime.messages, isEmpty);
      expect(seat.state.status, AiHistoryViewStatus.empty);

      parseGate.complete(fullMessages);
      await pumpEventQueue();

      expect(seat.runtime.messages, hasLength(fullMessages.length));
      expect(
        seat.runtime.messages.map((message) => message.id),
        fullMessages.map((message) => message.id),
      );
      expect(seat.state.status, AiHistoryViewStatus.ready);
    },
  );

  test('loadOlder keeps runtime content and never blanks', () async {
    holderMessages = messages(40);
    bumpCacheToken();
    await seat.load(
      session: session(),
      memberId: '',
      launchContext: ctx(session()),
    );
    expect(seat.runtime.messages, isNotEmpty);
    final before = List<AiMessage>.from(seat.runtime.messages);
    expect(seat.runtime.status, isNot(AiThreadStatus.loading));

    await seat.loadOlder();

    expect(seat.runtime.status, isNot(AiThreadStatus.loading));
    expect(seat.runtime.messages, isNotEmpty);
    expect(seat.runtime.messages.first.id, isNot(before.first.id));
    expect(seat.runtime.messages.last.id, before.last.id);
    expect(seat.state.status, AiHistoryViewStatus.ready);
  });

  group('timeline identity on refresh', () {
    test(
      'softReload with unchanged transcript preserves message instances',
      () async {
        holderMessages = messages(2);
        await seat.load(
          session: session(),
          memberId: '',
          launchContext: ctx(session()),
        );
        final before = List<AiMessage>.from(seat.loadedMessages);

        await seat.softReload();

        expect(seat.loadedMessages, hasLength(2));
        expect(identical(seat.loadedMessages[0], before[0]), isTrue);
        expect(identical(seat.loadedMessages[1], before[1]), isTrue);
      },
    );

    test('softReload append preserves prior message instances', () async {
      holderMessages = messages(2);
      await seat.load(
        session: session(),
        memberId: '',
        launchContext: ctx(session()),
      );
      final beforeFirst = seat.loadedMessages[0];
      final beforeSecond = seat.loadedMessages[1];

      holderMessages = messages(3);
      bumpCacheToken();
      await seat.softReload();

      expect(seat.loadedMessages, hasLength(3));
      expect(identical(seat.loadedMessages[0], beforeFirst), isTrue);
      expect(identical(seat.loadedMessages[1], beforeSecond), isTrue);
    });

    test('softReload tip growth after persist drops pending overlay', () async {
      holderMessages = messages(1);
      final current = session();
      await seat.load(
        session: current,
        memberId: '',
        launchContext: ctx(current),
      );
      final store = FailedMessageStore(
        fs: InMemoryFilesystem(),
        rootPath: '/teampilot',
      );
      await seat.persistPendingUser(
        store: store,
        workspaceId: current.workspaceId,
        sessionId: current.sessionId,
        text: 'in flight',
      );
      expect(
        seat.runtime.messages.where((m) => m.id.startsWith('pending:')),
        isNotEmpty,
      );

      holderMessages = messages(2);
      bumpCacheToken();
      await seat.softReload();
      await Future<void>.delayed(Duration.zero);

      expect(
        seat.runtime.messages.where((m) => m.id.startsWith('pending:')),
        isEmpty,
      );
      expect(await store.load(current.workspaceId, current.sessionId), isEmpty);
    });

    test(
      'pending overlay survives unchanged softReload without altering CLI identity',
      () async {
        holderMessages = messages(2);
        await seat.load(
          session: session(),
          memberId: '',
          launchContext: ctx(session()),
        );
        final beforeCli = List<AiMessage>.from(seat.loadedMessages);

        seat.enqueuePendingUser('typing...');
        expect(seat.runtime.messages.last.id, startsWith('pending:'));

        await seat.softReload();

        expect(seat.loadedMessages, hasLength(2));
        expect(identical(seat.loadedMessages[0], beforeCli[0]), isTrue);
        expect(identical(seat.loadedMessages[1], beforeCli[1]), isTrue);
        expect(
          seat.runtime.messages.where((m) => m.id.startsWith('pending:')),
          isNotEmpty,
        );
      },
    );
  });

  group('revealMessage', () {
    test(
      'expands the visible window to include a not-yet-loaded index',
      () async {
        holderMessages = messages(40);
        bumpCacheToken();
        await seat.load(
          session: session(),
          memberId: '',
          launchContext: ctx(session()),
        );

        // Initial window covers only the tail (kSessionHistoryInitialTurns).
        // The thread renders runtime.messages; loadedMessages is the full
        // transcript regardless of the window.
        final beforeIds = seat.runtime.messages.map((m) => m.id).toList();
        expect(beforeIds.length, lessThan(40));
        expect(beforeIds, isNot(contains('m-5')));

        seat.revealMessage(5);
        final afterIds = seat.runtime.messages.map((m) => m.id).toList();
        expect(afterIds.length, greaterThan(beforeIds.length));
        expect(afterIds.first, 'm-5');
        expect(afterIds, contains('m-5'));

        // Full loaded transcript is unchanged — reveal only widens the window.
        expect(seat.loadedMessages.length, 40);
        expect(seat.loadedMessages.first.id, 'm-0');
        expect(seat.loadedMessages[5].id, 'm-5');

        // Content before the revealed index stays hidden, so hasOlder is true.
        expect(seat.state.hasOlder, isTrue);
      },
    );

    test('no-op when the index is already visible', () async {
      holderMessages = messages(10);
      bumpCacheToken();
      await seat.load(
        session: session(),
        memberId: '',
        launchContext: ctx(session()),
      );

      final before = seat.runtime.messages.length;
      seat.revealMessage(0);
      expect(seat.runtime.messages.length, before);
    });

    test('ignores out-of-range indices', () async {
      holderMessages = messages(10);
      bumpCacheToken();
      await seat.load(
        session: session(),
        memberId: '',
        launchContext: ctx(session()),
      );

      final before = seat.runtime.messages.length;
      seat.revealMessage(-1);
      seat.revealMessage(100);
      expect(seat.runtime.messages.length, before);
    });
  });
}

class _NullPageReader implements AiTranscriptPageReader {
  @override
  Future<AiHistoryPage?> readLatest({
    required SessionHistoryContext ctx,
    required int limit,
  }) async => null;

  @override
  Future<AiHistoryPage?> readOlder({
    required SessionHistoryContext ctx,
    required AiHistoryCursor cursor,
    required int limit,
  }) async => null;
}
