import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:async';

import 'package:teampilot_common/agent_id.dart';
import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/ai_history_cubit.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_launch_context.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/runtime_context.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/cli/tasks/cli_task_board.dart';
import 'package:teampilot/services/chat/conversation/history/ai_history_loader.dart';
import 'package:teampilot/services/chat/conversation/history/ai_history_locator.dart';
import 'package:teampilot/services/chat/conversation/history/chat_transcript_find_controller.dart';
import 'package:teampilot/services/chat/conversation/history/session_history_context_builder.dart';
import 'package:teampilot/services/chat/conversation/history/session_history_pagination.dart';
import 'package:teampilot/services/chat/team_bus/persistence/bus_message_log.dart';
import 'package:teampilot/services/chat/team_bus/team_bus.dart';
import 'package:teampilot/services/chat/team_bus/team_message.dart';

import '../support/fake_ai_history_registry.dart';
import '../support/post_frame_test_harness.dart';

void main() {
  late _ScriptedLocator locator;
  late List<AiMessage> holderMessages;
  late String cacheToken;
  late AiHistoryLoader loader;
  late AiHistoryCubit cubit;

  void bumpCacheToken([String? next]) {
    cacheToken =
        next ?? 'token-${cacheToken.hashCode.abs()}-${holderMessages.length}';
  }

  ExternalStoreAiThreadRuntime seatRuntime({
    String sessionId = 'sess-a',
    String memberId = '',
  }) => cubit
      .ensureSeat(sessionId: sessionId, selectedMemberId: memberId)
      .runtime;

  AppSession simpleSession({String id = 'sess-a'}) => AppSession(
    sessionId: id,
    workspaceId: 'ws-1',
    folders: const [WorkspaceFolder(path: '/work/project')],
    cli: AgentId('claude'),
    createdAt: 1,
    updatedAt: 1,
  );

  WorkspaceLaunchContext launchCtx(AppSession s) => WorkspaceLaunchContext(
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
    locator = _ScriptedLocator();
    final fs = LocalFilesystem();
    loader = AiHistoryLoader(
      contextBuilder: SessionHistoryContextBuilder(
        registry: AgentCatalog.instance,
      ),
      resolveWorkContext: (_, {String? memberId}) async => RuntimeContext(
        target: RuntimeTarget.local(),
        filesystem: fs,
        home: '/tmp/ai-history-cubit',
        cwd: '/tmp/ai-history-cubit',
        appDataRoot: '/tmp/ai-history-cubit',
        paths: AppPaths('/tmp/ai-history-cubit'),
      ),
      locator: locator,
      registry: fakeAiHistoryRegistry(
        cli: const AgentId('claude'),
        adapter: _HolderAdapter(() => holderMessages),
      ),
      // SoftReload reuses loader cache when the token is unchanged (mtime/size
      // in production). Tests bump [cacheToken] when simulating transcript edits.
      resolveCacheToken: (_) async => cacheToken,
    );
    cubit = AiHistoryCubit(loader: loader);
  });

  tearDown(() async {
    await cubit.close();
    tearDownTestAppStorage();
  });

  test('load emits loading then ready and sets runtime messages', () async {
    holderMessages = messages(2);
    locator.emitBundle = true;

    final done = cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );
    expect(cubit.state.status, AiHistoryViewStatus.loading);
    expect(seatRuntime().status, AiThreadStatus.loading);
    await done;

    expect(cubit.state.status, AiHistoryViewStatus.ready);
    expect(cubit.state.totalMessageCount, 2);
    expect(cubit.state.hasOlder, isFalse);
    expect(seatRuntime().messages, hasLength(2));
    expect(seatRuntime().status, AiThreadStatus.idle);
  });

  test('empty load sets runtime empty', () async {
    locator.emitBundle = false;
    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );
    expect(cubit.state.status, AiHistoryViewStatus.empty);
    expect(seatRuntime().status, AiThreadStatus.empty);
    expect(seatRuntime().messages, isEmpty);
  });

  test('ignores stale generation when a newer load finishes first', () async {
    final first = Completer<AiTranscriptBundle?>();
    final second = Completer<AiTranscriptBundle?>();
    locator.queue
      ..add(first.future)
      ..add(second.future);

    final firstLoad = cubit.load(
      session: simpleSession(id: 's1'),
      memberId: '',
      launchContext: launchCtx(simpleSession(id: 's1')),
    );
    final secondLoad = cubit.load(
      session: simpleSession(id: 's2'),
      memberId: '',
      launchContext: launchCtx(simpleSession(id: 's2')),
    );

    holderMessages = [
      const AiMessage(
        id: 'second',
        role: AiRole.user,
        parts: [AiTextPart(text: 'second')],
      ),
    ];
    second.complete(_dummyBundle());
    await secondLoad;
    expect(cubit.state.sessionId, 's2');
    expect(seatRuntime(sessionId: 's2').messages.single.id, 'second');

    holderMessages = [
      const AiMessage(
        id: 'first',
        role: AiRole.user,
        parts: [AiTextPart(text: 'first')],
      ),
    ];
    first.complete(_dummyBundle());
    await firstLoad;

    // Focused facade state stays on s2; seat s1 may finish independently.
    expect(cubit.state.sessionId, 's2');
    expect(seatRuntime(sessionId: 's2').messages.single.id, 'second');
  });

  test('windows to recent messages and loadOlder expands slice', () async {
    holderMessages = messages(50);
    locator.emitBundle = true;

    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );
    expect(cubit.state.totalMessageCount, 50);
    expect(seatRuntime().messages, hasLength(kSessionHistoryInitialTurns));
    expect(seatRuntime().messages.first.id, 'm-20');
    expect(seatRuntime().messages.last.id, 'm-49');
    expect(cubit.state.hasOlder, isTrue);

    cubit.loadOlder();
    expect(seatRuntime().messages, hasLength(50));
    expect(cubit.state.hasOlder, isFalse);
    expect(cubit.state.isLoadingOlder, isFalse);
  });

  test('publishes recent page before older history', () async {
    final all = _pagedHistoryMessages();
    final recent = all.sublist(all.length - kSessionHistoryInitialTurns);
    final older = all.sublist(0, all.length - kSessionHistoryInitialTurns);
    final parseGate = Completer<void>();
    final adapter = _GatedParseAdapter(all, parseGate);
    final reader = _FakePageReader(latest: recent, older: older);
    final fs = LocalFilesystem();
    final pagedLoader = AiHistoryLoader(
      contextBuilder: SessionHistoryContextBuilder(
        registry: AgentCatalog.instance,
      ),
      resolveWorkContext: (_, {String? memberId}) async => RuntimeContext(
        target: RuntimeTarget.local(),
        filesystem: fs,
        home: '/tmp/ai-history-cubit-page',
        cwd: '/tmp/ai-history-cubit-page',
        appDataRoot: '/tmp/ai-history-cubit-page',
        paths: AppPaths('/tmp/ai-history-cubit-page'),
      ),
      locator: _ScriptedLocator()..emitBundle = true,
      registry: fakeAiHistoryRegistry(
        cli: const AgentId('claude'),
        adapter: adapter,
        pageReader: reader,
        locate: (_) async => _dummyBundle(),
      ),
      resolveCacheToken: (_) async => 'page-token-1',
    );
    final pagedCubit = AiHistoryCubit(loader: pagedLoader);
    addTearDown(pagedCubit.close);

    ExternalStoreAiThreadRuntime runtime() => pagedCubit
        .ensureSeat(sessionId: 'sess-a', selectedMemberId: '')
        .runtime;

    await pagedCubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );

    expect(pagedCubit.state.status, AiHistoryViewStatus.ready);
    expect(runtime().messages.map((m) => m.id), recent.map((m) => m.id));
    expect(pagedCubit.state.hasOlder, isTrue);
    expect(parseGate.isCompleted, isFalse);

    pagedCubit.enqueuePendingUser('keep-me');
    final recentCliBefore = runtime().messages
        .where((m) => m.id.startsWith('m-'))
        .toList();
    await pagedCubit.loadOlder();

    final cliAfter = runtime().messages
        .where((m) => m.id.startsWith('m-'))
        .toList();
    expect(cliAfter.map((m) => m.id), [...older, ...recent].map((m) => m.id));
    for (var i = 0; i < recentCliBefore.length; i++) {
      expect(
        identical(cliAfter[older.length + i], recentCliBefore[i]),
        isTrue,
        reason: 'loadOlder must retain recent message instances',
      );
    }
    expect(runtime().messages.last.role, AiRole.user);
    expect(
      (runtime().messages.last.parts.single as AiTextPart).text,
      'keep-me',
    );
    expect(pagedCubit.state.hasOlder, isFalse);
    expect(pagedCubit.state.isLoadingOlder, isFalse);
    expect(parseGate.isCompleted, isFalse);

    parseGate.complete();
    final full = await pagedLoader.fullIndex(sessionId: 'sess-a', memberId: '');
    expect(full, isNotNull);
    expect(full!.messages.map((m) => m.id), all.map((m) => m.id));

    await Future<void>.delayed(Duration.zero);
    final seat = pagedCubit.ensureSeat(
      sessionId: 'sess-a',
      selectedMemberId: '',
    );
    expect(
      reduceCliTaskBoard(seat.loadedMessages).tasks.map((t) => t.subject),
      contains('old-task'),
    );
    final finder = ChatTranscriptFindController(
      messagesProvider: () => seat.loadedMessages,
    );
    addTearDown(finder.dispose);
    finder.search('msg-1');
    expect(finder.hits, isNotEmpty);
    expect(finder.hits.first.messageId, 'm-1');
  });

  test(
    'full index consumers see old task-create messages outside the display window',
    () async {
      final all = _pagedHistoryMessages();
      final recent = all.sublist(all.length - kSessionHistoryInitialTurns);
      final older = all.sublist(0, all.length - kSessionHistoryInitialTurns);
      final parseGate = Completer<void>();
      final adapter = _GatedParseAdapter(all, parseGate);
      final reader = _FakePageReader(latest: recent, older: older);
      final fs = LocalFilesystem();
      final pagedLoader = AiHistoryLoader(
        contextBuilder: SessionHistoryContextBuilder(
          registry: AgentCatalog.instance,
        ),
        resolveWorkContext: (_, {String? memberId}) async => RuntimeContext(
          target: RuntimeTarget.local(),
          filesystem: fs,
          home: '/tmp/ai-history-cubit-full-index',
          cwd: '/tmp/ai-history-cubit-full-index',
          appDataRoot: '/tmp/ai-history-cubit-full-index',
          paths: AppPaths('/tmp/ai-history-cubit-full-index'),
        ),
        locator: _ScriptedLocator()..emitBundle = true,
        registry: fakeAiHistoryRegistry(
          cli: const AgentId('claude'),
          adapter: adapter,
          pageReader: reader,
          locate: (_) async => _dummyBundle(),
        ),
        resolveCacheToken: (_) async => 'page-token-full-index',
      );
      final pagedCubit = AiHistoryCubit(loader: pagedLoader);
      addTearDown(pagedCubit.close);

      await pagedCubit.load(
        session: simpleSession(),
        memberId: '',
        launchContext: launchCtx(simpleSession()),
      );
      final seat = pagedCubit.ensureSeat(
        sessionId: 'sess-a',
        selectedMemberId: '',
      );
      expect(seat.runtime.messages.map((m) => m.id), recent.map((m) => m.id));
      expect(
        seat.runtime.messages.map((m) => m.id),
        isNot(contains('m-0')),
        reason: 'display window must not include the oldest task-create',
      );

      parseGate.complete();
      await pagedLoader.fullIndex(sessionId: 'sess-a', memberId: '');
      for (var i = 0; i < 40 && seat.loadedMessages.length < all.length; i++) {
        await Future<void>.delayed(Duration.zero);
      }

      expect(seat.loadedMessages.map((m) => m.id), all.map((m) => m.id));
      expect(
        seat.runtime.messages.map((m) => m.id),
        recent.map((m) => m.id),
        reason: 'hydrating the full index must not expand the display window',
      );
      expect(
        reduceCliTaskBoard(seat.loadedMessages).tasks.map((t) => t.subject),
        contains('old-task'),
      );
      expect(
        reduceCliTaskBoard(seat.runtime.messages).tasks.map((t) => t.subject),
        isNot(contains('old-task')),
        reason:
            'task-create consumers must scan loadedMessages, not the window',
      );
    },
  );

  test(
    'chat find scans the full index rather than only the display window',
    () async {
      final all = _pagedHistoryMessages();
      final recent = all.sublist(all.length - kSessionHistoryInitialTurns);
      final older = all.sublist(0, all.length - kSessionHistoryInitialTurns);
      final parseGate = Completer<void>();
      final adapter = _GatedParseAdapter(all, parseGate);
      final reader = _FakePageReader(latest: recent, older: older);
      final fs = LocalFilesystem();
      final pagedLoader = AiHistoryLoader(
        contextBuilder: SessionHistoryContextBuilder(
          registry: AgentCatalog.instance,
        ),
        resolveWorkContext: (_, {String? memberId}) async => RuntimeContext(
          target: RuntimeTarget.local(),
          filesystem: fs,
          home: '/tmp/ai-history-cubit-find',
          cwd: '/tmp/ai-history-cubit-find',
          appDataRoot: '/tmp/ai-history-cubit-find',
          paths: AppPaths('/tmp/ai-history-cubit-find'),
        ),
        locator: _ScriptedLocator()..emitBundle = true,
        registry: fakeAiHistoryRegistry(
          cli: const AgentId('claude'),
          adapter: adapter,
          pageReader: reader,
          locate: (_) async => _dummyBundle(),
        ),
        resolveCacheToken: (_) async => 'page-token-find',
      );
      final pagedCubit = AiHistoryCubit(loader: pagedLoader);
      addTearDown(pagedCubit.close);

      await pagedCubit.load(
        session: simpleSession(),
        memberId: '',
        launchContext: launchCtx(simpleSession()),
      );
      final seat = pagedCubit.ensureSeat(
        sessionId: 'sess-a',
        selectedMemberId: '',
      );

      parseGate.complete();
      await pagedLoader.fullIndex(sessionId: 'sess-a', memberId: '');
      for (var i = 0; i < 40 && seat.loadedMessages.length < all.length; i++) {
        await Future<void>.delayed(Duration.zero);
      }

      expect(seat.runtime.messages.map((m) => m.id), isNot(contains('m-1')));

      final windowFinder = ChatTranscriptFindController(
        messagesProvider: () => seat.runtime.messages,
      );
      addTearDown(windowFinder.dispose);
      windowFinder.search('msg-1');
      expect(
        windowFinder.hits,
        isEmpty,
        reason: 'the visible window does not contain the oldest user text',
      );

      final indexFinder = ChatTranscriptFindController(
        messagesProvider: () => seat.loadedMessages,
      );
      addTearDown(indexFinder.dispose);
      indexFinder.search('msg-1');
      expect(indexFinder.hits, isNotEmpty);
      expect(indexFinder.hits.first.messageId, 'm-1');
    },
  );

  test(
    'softReload after fullIndex keeps the hydrated loadedMessages',
    () async {
      final all = _pagedHistoryMessages();
      final recent = all.sublist(all.length - kSessionHistoryInitialTurns);
      final older = all.sublist(0, all.length - kSessionHistoryInitialTurns);
      final parseGate = Completer<void>();
      final adapter = _GatedParseAdapter(all, parseGate);
      final reader = _FakePageReader(latest: recent, older: older);
      final fs = LocalFilesystem();
      final pagedLoader = AiHistoryLoader(
        contextBuilder: SessionHistoryContextBuilder(
          registry: AgentCatalog.instance,
        ),
        resolveWorkContext: (_, {String? memberId}) async => RuntimeContext(
          target: RuntimeTarget.local(),
          filesystem: fs,
          home: '/tmp/ai-history-cubit-soft-reload-index',
          cwd: '/tmp/ai-history-cubit-soft-reload-index',
          appDataRoot: '/tmp/ai-history-cubit-soft-reload-index',
          paths: AppPaths('/tmp/ai-history-cubit-soft-reload-index'),
        ),
        locator: _ScriptedLocator()..emitBundle = true,
        registry: fakeAiHistoryRegistry(
          cli: const AgentId('claude'),
          adapter: adapter,
          pageReader: reader,
          locate: (_) async => _dummyBundle(),
        ),
        resolveCacheToken: (_) async => 'page-token-soft-reload-index',
      );
      final pagedCubit = AiHistoryCubit(loader: pagedLoader);
      addTearDown(pagedCubit.close);

      await pagedCubit.load(
        session: simpleSession(),
        memberId: '',
        launchContext: launchCtx(simpleSession()),
      );
      final seat = pagedCubit.ensureSeat(
        sessionId: 'sess-a',
        selectedMemberId: '',
      );
      expect(seat.runtime.messages.map((m) => m.id), recent.map((m) => m.id));
      expect(pagedCubit.state.hasOlder, isTrue);

      parseGate.complete();
      await pagedLoader.fullIndex(sessionId: 'sess-a', memberId: '');
      for (var i = 0; i < 40 && seat.loadedMessages.length < all.length; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(seat.loadedMessages.map((m) => m.id), all.map((m) => m.id));
      expect(
        reduceCliTaskBoard(seat.loadedMessages).tasks.map((t) => t.subject),
        contains('old-task'),
      );

      await pagedCubit.softReload();

      expect(
        seat.loadedMessages.map((m) => m.id),
        all.map((m) => m.id),
        reason: 'unchanged-token softReload must keep the hydrated full index',
      );
      expect(
        reduceCliTaskBoard(seat.loadedMessages).tasks.map((t) => t.subject),
        contains('old-task'),
        reason: 'task-create consumers must still see rows outside the page',
      );
      expect(
        seat.runtime.messages.map((m) => m.id),
        recent.map((m) => m.id),
        reason: 'softReload must not expand or shrink the display window',
      );
      expect(
        pagedCubit.state.hasOlder,
        isTrue,
        reason: 'the display window is still a suffix of the full index',
      );
      final finder = ChatTranscriptFindController(
        messagesProvider: () => seat.loadedMessages,
      );
      addTearDown(finder.dispose);
      finder.search('msg-1');
      expect(finder.hits, isNotEmpty);
      expect(finder.hits.first.messageId, 'm-1');
    },
  );

  test(
    'loadOlder page failure keeps runtime and reports a soft error',
    () async {
      final all = _pagedHistoryMessages();
      final recent = all.sublist(all.length - kSessionHistoryInitialTurns);
      final older = all.sublist(0, all.length - kSessionHistoryInitialTurns);
      final parseGate = Completer<void>();
      final adapter = _GatedParseAdapter(all, parseGate);
      final reader = _FakePageReader(
        latest: recent,
        older: older,
        olderError: StateError('older page boom'),
      );
      final fs = LocalFilesystem();
      final pagedLoader = AiHistoryLoader(
        contextBuilder: SessionHistoryContextBuilder(
          registry: AgentCatalog.instance,
        ),
        resolveWorkContext: (_, {String? memberId}) async => RuntimeContext(
          target: RuntimeTarget.local(),
          filesystem: fs,
          home: '/tmp/ai-history-cubit-page-fail',
          cwd: '/tmp/ai-history-cubit-page-fail',
          appDataRoot: '/tmp/ai-history-cubit-page-fail',
          paths: AppPaths('/tmp/ai-history-cubit-page-fail'),
        ),
        locator: _ScriptedLocator()..emitBundle = true,
        registry: fakeAiHistoryRegistry(
          cli: const AgentId('claude'),
          adapter: adapter,
          pageReader: reader,
          locate: (_) async => _dummyBundle(),
        ),
        resolveCacheToken: (_) async => 'page-token-fail',
      );
      final pagedCubit = AiHistoryCubit(loader: pagedLoader);
      addTearDown(pagedCubit.close);
      addTearDown(parseGate.complete);

      await pagedCubit.load(
        session: simpleSession(),
        memberId: '',
        launchContext: launchCtx(simpleSession()),
      );
      final before = List<AiMessage>.from(
        pagedCubit
            .ensureSeat(sessionId: 'sess-a', selectedMemberId: '')
            .runtime
            .messages,
      );

      await pagedCubit.loadOlder();

      expect(
        pagedCubit
            .ensureSeat(sessionId: 'sess-a', selectedMemberId: '')
            .runtime
            .messages
            .map((m) => m.id),
        before.map((m) => m.id),
      );
      expect(pagedCubit.state.isLoadingOlder, isFalse);
      expect(pagedCubit.state.softReloadError, contains('older page boom'));
      expect(pagedCubit.state.status, AiHistoryViewStatus.ready);
    },
  );

  test('error sets runtime error', () async {
    locator.error = StateError('boom');
    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );
    expect(cubit.state.status, AiHistoryViewStatus.error);
    expect(cubit.state.errorMessage, contains('boom'));
    expect(seatRuntime().status, AiThreadStatus.error);
  });

  test('softReload with unchanged cache token does not re-locate', () async {
    var locateCalls = 0;
    locator.onLocate = () => locateCalls++;
    holderMessages = messages(2);
    locator.emitBundle = true;

    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );
    expect(locateCalls, 1);

    await cubit.softReload();
    expect(locateCalls, 1);
    expect(cubit.state.totalMessageCount, 2);
  });

  test(
    'softReload identical transcript early-exits without stream emit',
    () async {
      holderMessages = messages(2);
      locator.emitBundle = true;
      await cubit.load(
        session: simpleSession(),
        memberId: '',
        launchContext: launchCtx(simpleSession()),
      );

      final emissions = <AiHistoryState>[];
      final sub = cubit.stream.listen(emissions.add);
      await cubit.softReload();
      await sub.cancel();

      expect(emissions, isEmpty);
    },
  );

  test(
    'softReload grows visibleCount by tip delta and preserves start',
    () async {
      holderMessages = messages(40);
      locator.emitBundle = true;

      await cubit.load(
        session: simpleSession(),
        memberId: '',
        launchContext: launchCtx(simpleSession()),
      );
      expect(seatRuntime().messages, hasLength(kSessionHistoryInitialTurns));
      expect(seatRuntime().messages.first.id, 'm-10');

      cubit.loadOlder();
      expect(cubit.state.totalMessageCount, 40);
      expect(seatRuntime().messages, hasLength(40));
      expect(seatRuntime().messages.first.id, 'm-0');

      holderMessages = messages(42);
      bumpCacheToken();
      await cubit.softReload();

      expect(cubit.state.totalMessageCount, 42);
      expect(seatRuntime().messages, hasLength(42));
      expect(seatRuntime().messages.first.id, 'm-0');
      expect(seatRuntime().messages.last.id, 'm-41');
      expect(cubit.state.hasOlder, isFalse);
    },
  );

  test('softReload does not emit loading when already ready', () async {
    holderMessages = messages(2);
    locator.emitBundle = true;
    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );
    expect(cubit.state.status, AiHistoryViewStatus.ready);

    final statuses = <AiHistoryViewStatus>[];
    final sub = cubit.stream.listen((s) => statuses.add(s.status));

    holderMessages = messages(3);
    bumpCacheToken();
    await cubit.softReload();
    await sub.cancel();

    expect(statuses, isNot(contains(AiHistoryViewStatus.loading)));
    expect(cubit.state.status, AiHistoryViewStatus.ready);
    expect(cubit.state.totalMessageCount, 3);
  });

  test('softReload truncate clamps visibleCount', () async {
    holderMessages = messages(40);
    locator.emitBundle = true;
    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );
    cubit.loadOlder();
    expect(seatRuntime().messages, hasLength(40));

    holderMessages = messages(25);
    bumpCacheToken();
    await cubit.softReload();

    expect(cubit.state.totalMessageCount, 25);
    expect(seatRuntime().messages, hasLength(25));
    expect(seatRuntime().messages.first.id, 'm-0');
    expect(seatRuntime().messages.last.id, 'm-24');
  });

  test('pending user merges then drops on matching tip user text', () async {
    holderMessages = messages(2);
    locator.emitBundle = true;
    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );

    cubit.enqueuePendingUser('hello   world');
    expect(cubit.state.awaitingAssistant, isTrue);
    expect(seatRuntime().messages, hasLength(3));
    expect(seatRuntime().messages.last.id, startsWith('pending:'));
    expect(
      (seatRuntime().messages.last.parts.single as AiTextPart).text,
      'hello   world',
    );

    holderMessages = [
      ...messages(2),
      const AiMessage(
        id: 'u-hello',
        role: AiRole.user,
        parts: [AiTextPart(text: 'hello world')],
      ),
    ];
    bumpCacheToken();
    await cubit.softReload();

    expect(
      seatRuntime().messages.where((m) => m.id.startsWith('pending:')),
      isEmpty,
    );
    expect(seatRuntime().messages.last.id, 'u-hello');
    // Pending flushed but tip is still user — keep awaiting until assistant tip.
    expect(cubit.state.awaitingAssistant, isTrue);

    holderMessages = [
      ...holderMessages,
      const AiMessage(
        id: 'a-1',
        role: AiRole.assistant,
        parts: [AiTextPart(text: 'hi')],
      ),
    ];
    bumpCacheToken();
    await cubit.softReload();
    expect(cubit.state.awaitingAssistant, isTrue);
    // Assistant tip is held for idleAfter-aligned window.
    expect(cubit.hasHeldAssistantTip, isTrue);
    expect(seatRuntime().messages.last.id, 'u-hello');

    holderMessages = [
      ...holderMessages,
      const AiMessage(
        id: 'a-2',
        role: AiRole.assistant,
        parts: [AiTextPart(text: 'more')],
      ),
    ];
    bumpCacheToken();
    await cubit.softReload();
    expect(cubit.state.awaitingAssistant, isTrue);
    expect(cubit.hasHeldAssistantTip, isTrue);
    expect(seatRuntime().messages.last.id, 'u-hello');

    // Still working after hold: reveal tip, keep Running.
    await Future<void>.delayed(
      AiHistoryCubit.tipHoldAfterAssistant + const Duration(milliseconds: 50),
    );
    expect(cubit.state.awaitingAssistant, isTrue);
    expect(cubit.hasHeldAssistantTip, isFalse);
    expect(seatRuntime().messages.last.id, 'a-2');

    cubit.flushHeldTip(endAwaiting: true);
    expect(cubit.state.awaitingAssistant, isFalse);
  });

  test(
    'softReload after idle clear does not revive awaiting via leftover pending',
    () async {
      // Turn ended (sidebar working cleared) while optimistic pending is still
      // unmatched — softReload must not force Running chrome back on.
      holderMessages = messages(2);
      locator.emitBundle = true;
      await cubit.load(
        session: simpleSession(),
        memberId: '',
        launchContext: launchCtx(simpleSession()),
      );

      cubit.enqueuePendingUser('stop me');
      expect(cubit.state.awaitingAssistant, isTrue);

      cubit.flushHeldTip(endAwaiting: true);
      expect(cubit.state.awaitingAssistant, isFalse);
      expect(
        seatRuntime().messages.where((m) => m.id.startsWith('pending:')),
        isNotEmpty,
      );

      await cubit.softReload();

      expect(cubit.state.awaitingAssistant, isFalse);
      expect(
        seatRuntime().messages.where((m) => m.id.startsWith('pending:')),
        isNotEmpty,
      );
    },
  );

  test('read mailbox mail merged via timeline survives softReload', () async {
    holderMessages = messages(2);
    locator.emitBundle = true;

    var mailboxRecords = <LoggedMessage>[];
    await cubit.close();
    cubit = AiHistoryCubit(
      loader: loader,
      loadMailboxRecords: (sessionId, memberId) async => mailboxRecords,
    );

    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );

    mailboxRecords = [
      LoggedMessage(
        seq: 0,
        message: const TeamMessage(
          id: 'mail-1',
          from: TeamBus.userSenderId,
          to: 'dev',
          content: 'follow up',
        ),
        createdAt: 3000,
        read: true,
      ),
    ];
    await cubit.refreshMailboxTimeline();
    expect(cubit.state.awaitingAssistant, isFalse);
    expect(seatRuntime().messages, hasLength(3));
    expect(seatRuntime().messages.last.id, 'mailbox:mail-1');

    holderMessages = [
      ...messages(2),
      const AiMessage(
        id: 'a-new',
        role: AiRole.assistant,
        parts: [AiTextPart(text: 'working')],
      ),
    ];
    bumpCacheToken();
    await cubit.softReload();

    expect(seatRuntime().messages.map((m) => m.id).toList(), [
      'm-0',
      'm-1',
      'a-new',
      'mailbox:mail-1',
    ]);
  });

  test('held assistant tip flushes immediately on idle endAwaiting', () async {
    holderMessages = messages(1);
    locator.emitBundle = true;
    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );

    cubit.enqueuePendingUser('hello');
    holderMessages = [
      ...messages(1),
      const AiMessage(
        id: 'u-1',
        role: AiRole.user,
        parts: [AiTextPart(text: 'hello')],
      ),
      const AiMessage(
        id: 'a-1',
        role: AiRole.assistant,
        parts: [AiTextPart(text: 'hi')],
      ),
    ];
    bumpCacheToken();
    await cubit.softReload();
    expect(cubit.hasHeldAssistantTip, isTrue);
    expect(seatRuntime().messages.last.id, 'u-1');

    cubit.flushHeldTip(endAwaiting: true);
    expect(cubit.hasHeldAssistantTip, isFalse);
    expect(cubit.state.awaitingAssistant, isFalse);
    expect(seatRuntime().messages.last.id, 'a-1');
  });

  test('enqueuePendingUser replaces the previous pending overlay', () async {
    holderMessages = messages(1);
    locator.emitBundle = true;
    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );

    cubit.enqueuePendingUser('a');
    cubit.enqueuePendingUser('b');
    final pendings = seatRuntime().messages
        .where((m) => m.id.startsWith('pending:'))
        .toList();
    expect(pendings, hasLength(1));
    expect((pendings.single.parts.single as AiTextPart).text, 'b');
  });

  test('a new CLI assistant message clears the pending overlay', () async {
    holderMessages = messages(1);
    locator.emitBundle = true;
    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );

    cubit.enqueuePendingUser('hello');
    expect(
      seatRuntime().messages.where((m) => m.id.startsWith('pending:')),
      hasLength(1),
    );

    holderMessages = [
      ...messages(1),
      const AiMessage(
        id: 'a-1',
        role: AiRole.assistant,
        parts: [AiTextPart(text: 'hi')],
      ),
    ];
    bumpCacheToken();
    await cubit.softReload();

    expect(
      seatRuntime().messages.where((m) => m.id.startsWith('pending:')),
      isEmpty,
    );
  });

  test(
    'a new user message clears pending even when the CLI tip id is unchanged',
    () async {
      holderMessages = [
        const AiMessage(
          id: 'm-0',
          role: AiRole.user,
          parts: [AiTextPart(text: 'msg-0')],
        ),
        const AiMessage(
          id: 'a-1',
          role: AiRole.assistant,
          parts: [AiTextPart(text: 'hi')],
        ),
      ];
      locator.emitBundle = true;
      await cubit.load(
        session: simpleSession(),
        memberId: '',
        launchContext: launchCtx(simpleSession()),
      );

      cubit.enqueuePendingUser('follow up');
      holderMessages = [
        holderMessages[0],
        const AiMessage(
          id: 'u-new',
          role: AiRole.user,
          parts: [AiTextPart(text: 'follow up')],
        ),
        holderMessages[1],
      ];
      bumpCacheToken();
      await cubit.softReload();

      expect(
        seatRuntime().messages.where((m) => m.id.startsWith('pending:')),
        isEmpty,
      );
    },
  );

  test('loadOlder prepend does not clear the pending overlay', () async {
    holderMessages = messages(50);
    locator.emitBundle = true;
    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );

    cubit.enqueuePendingUser('keep-me');
    cubit.loadOlder();

    expect(
      seatRuntime().messages.where((m) => m.id.startsWith('pending:')),
      hasLength(1),
    );
    expect(
      (seatRuntime().messages.last.parts.single as AiTextPart).text,
      'keep-me',
    );
  });

  test('command-expanded user turn reconciles the typed pending bubble', () async {
    // A slash-command message from compose is recorded by the CLI as
    // <command-message>/<command-name>/<command-args> markup — the recorded
    // user turn is a CLI rewrite, not the typed text. Reconciliation must not
    // depend on text, or the pending bubble sticks at the tip forever.
    holderMessages = messages(1);
    locator.emitBundle = true;
    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );

    cubit.enqueuePendingUser(
      r'/using-git-worktrees /subagent-driven-development 开始吧',
    );
    expect(
      seatRuntime().messages.where((m) => m.id.startsWith('pending:')),
      hasLength(1),
    );

    holderMessages = [
      ...messages(1),
      const AiMessage(
        id: 'u-cmd',
        role: AiRole.user,
        parts: [
          AiTextPart(
            text:
                '<command-message>superpowers:using-git-worktrees</command-message>\n'
                '<command-name>/superpowers:using-git-worktrees</command-name>\n'
                '<command-args>开始吧</command-args>',
          ),
        ],
      ),
      const AiMessage(
        id: 'a-1',
        role: AiRole.assistant,
        parts: [AiTextPart(text: 'on it')],
      ),
    ];
    bumpCacheToken();
    await cubit.softReload();

    expect(
      seatRuntime().messages.where((m) => m.id.startsWith('pending:')),
      isEmpty,
      reason: 'pending should reconcile to the command-expanded real message',
    );
    expect(seatRuntime().messages.last.id, 'u-cmd');
  });

  test(
    'enqueuePendingUser on empty promotes to ready with pending tip',
    () async {
      locator.emitBundle = false;
      await cubit.load(
        session: simpleSession(),
        memberId: '',
        launchContext: launchCtx(simpleSession()),
      );
      expect(cubit.state.status, AiHistoryViewStatus.empty);

      cubit.enqueuePendingUser('continue me');

      expect(cubit.state.status, AiHistoryViewStatus.ready);
      expect(seatRuntime().messages, hasLength(1));
      expect(seatRuntime().messages.single.id, startsWith('pending:'));
      expect(
        (seatRuntime().messages.single.parts.single as AiTextPart).text,
        'continue me',
      );
    },
  );

  test('seedPendingUser applies immediately when already on seat', () async {
    locator.emitBundle = false;
    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );

    cubit.seedPendingUser(
      sessionId: 'sess-a',
      memberId: '',
      text: 'from landing',
    );

    expect(cubit.state.awaitingAssistant, isTrue);
    expect(cubit.state.status, AiHistoryViewStatus.ready);
    expect(
      (seatRuntime().messages.single.parts.single as AiTextPart).text,
      'from landing',
    );
  });

  test('seedPendingUser survives seat load clearPendings', () async {
    locator.emitBundle = false;
    await cubit.load(
      session: simpleSession(id: 'old'),
      memberId: '',
      launchContext: launchCtx(simpleSession(id: 'old')),
    );

    cubit.seedPendingUser(
      sessionId: 'sess-a',
      memberId: '',
      text: 'landing prompt',
    );
    expect(cubit.state.awaitingAssistant, isFalse);

    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );

    expect(cubit.state.awaitingAssistant, isTrue);
    expect(cubit.state.status, AiHistoryViewStatus.ready);
    expect(
      (seatRuntime().messages.single.parts.single as AiTextPart).text,
      'landing prompt',
    );
  });

  test('enqueuePendingUser during loading promotes to ready', () async {
    locator.emitBundle = false;
    final loadFuture = cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );
    // Mid-load: seat already set, status still loading.
    expect(cubit.state.status, AiHistoryViewStatus.loading);
    expect(cubit.state.sessionId, 'sess-a');

    cubit.seedPendingUser(
      sessionId: 'sess-a',
      memberId: '',
      text: 'eager landing',
    );

    expect(cubit.state.status, AiHistoryViewStatus.ready);
    expect(cubit.state.awaitingAssistant, isTrue);
    expect(
      (seatRuntime().messages.single.parts.single as AiTextPart).text,
      'eager landing',
    );

    await loadFuture;
    expect(cubit.state.status, AiHistoryViewStatus.ready);
    expect(cubit.state.awaitingAssistant, isTrue);
    expect(
      (seatRuntime().messages.single.parts.single as AiTextPart).text,
      'eager landing',
    );
  });

  test(
    'cancelSeedPendingUser drops stored seed and matching pending',
    () async {
      locator.emitBundle = false;
      cubit.seedPendingUser(
        sessionId: 'sess-a',
        memberId: '',
        text: 'will fail',
      );
      cubit.cancelSeedPendingUser(sessionId: 'sess-a', text: 'will fail');

      await cubit.load(
        session: simpleSession(),
        memberId: '',
        launchContext: launchCtx(simpleSession()),
      );

      expect(cubit.state.awaitingAssistant, isFalse);
      expect(cubit.state.status, AiHistoryViewStatus.empty);
      expect(seatRuntime().messages, isEmpty);
    },
  );

  test(
    'softReloadOrLoad keeps pending-only first bubble when transcript still missing',
    () async {
      locator.emitBundle = false;
      await cubit.load(
        session: simpleSession(),
        memberId: '',
        launchContext: launchCtx(simpleSession()),
      );
      cubit.enqueuePendingUser('能不能做个番茄钟');
      expect(cubit.state.status, AiHistoryViewStatus.ready);
      expect(cubit.state.awaitingAssistant, isTrue);

      // Remount / switch-back path — transcript still not locatable.
      bumpCacheToken();
      await cubit.softReloadOrLoad(
        session: simpleSession(),
        memberId: '',
        launchContext: launchCtx(simpleSession()),
      );

      expect(cubit.state.status, AiHistoryViewStatus.ready);
      expect(cubit.state.awaitingAssistant, isTrue);
      expect(
        (seatRuntime().messages.single.parts.single as AiTextPart).text,
        '能不能做个番茄钟',
      );
    },
  );

  test(
    'softReloadOrLoad soft-reloads when already ready for same seat',
    () async {
      holderMessages = messages(2);
      locator.emitBundle = true;
      await cubit.load(
        session: simpleSession(),
        memberId: '',
        launchContext: launchCtx(simpleSession()),
      );
      expect(cubit.state.status, AiHistoryViewStatus.ready);

      final statuses = <AiHistoryViewStatus>[];
      final sub = cubit.stream.listen((s) => statuses.add(s.status));

      holderMessages = messages(3);
      bumpCacheToken();
      await cubit.softReloadOrLoad(
        session: simpleSession(),
        memberId: '',
        launchContext: launchCtx(simpleSession()),
      );
      await sub.cancel();

      expect(statuses, isNot(contains(AiHistoryViewStatus.loading)));
      expect(cubit.state.status, AiHistoryViewStatus.ready);
      expect(cubit.state.totalMessageCount, 3);
    },
  );

  test('softReloadIfSession soft-reloads when ready for session', () async {
    holderMessages = messages(2);
    locator.emitBundle = true;
    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );
    expect(cubit.state.status, AiHistoryViewStatus.ready);

    final statuses = <AiHistoryViewStatus>[];
    final sub = cubit.stream.listen((s) => statuses.add(s.status));

    holderMessages = messages(4);
    bumpCacheToken();
    await cubit.softReloadIfSession('sess-a');
    await sub.cancel();

    expect(statuses, isNot(contains(AiHistoryViewStatus.loading)));
    expect(cubit.state.status, AiHistoryViewStatus.ready);
    expect(cubit.state.totalMessageCount, 4);
  });

  test('softReload no-ops after seat clear / generation bump', () async {
    holderMessages = messages(2);
    locator.emitBundle = true;
    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );

    final delayed = Completer<AiTranscriptBundle?>();
    locator.queue.add(delayed.future);

    final soft = cubit.softReload();
    cubit.clear();
    expect(cubit.state.status, AiHistoryViewStatus.empty);

    holderMessages = messages(5);
    delayed.complete(_dummyBundle());
    await soft;

    expect(cubit.state.status, AiHistoryViewStatus.empty);
    expect(cubit.seatOf(sessionId: 'sess-a', selectedMemberId: ''), isNull);
    expect(cubit.state.totalMessageCount, 0);
  });

  test(
    'mailbox: read user mail merges between CLI messages by createdAt',
    () async {
      holderMessages = [
        AiMessage(
          id: 'u-1',
          role: AiRole.user,
          parts: const [AiTextPart(text: 'cli user')],
          createdAt: DateTime.fromMillisecondsSinceEpoch(1000),
        ),
        AiMessage(
          id: 'a-1',
          role: AiRole.assistant,
          parts: const [AiTextPart(text: 'cli assistant')],
          createdAt: DateTime.fromMillisecondsSinceEpoch(3000),
        ),
      ];
      locator.emitBundle = true;

      await cubit.close();
      cubit = AiHistoryCubit(
        loader: loader,
        loadMailboxRecords: (sessionId, memberId) async => [
          LoggedMessage(
            seq: 0,
            message: const TeamMessage(
              id: 'mail-1',
              from: TeamBus.userSenderId,
              to: 'dev',
              content: 'mailbox user',
            ),
            createdAt: 2000,
            read: true,
          ),
        ],
      );

      await cubit.load(
        session: simpleSession(),
        memberId: '',
        launchContext: launchCtx(simpleSession()),
      );

      final ids = seatRuntime().messages.map((m) => m.id).toList();
      expect(ids, ['u-1', 'mailbox:mail-1', 'a-1']);
      final mailboxMsg = seatRuntime().messages[1];
      expect(mailboxMsg.id, startsWith('mailbox:'));
      expect(mailboxMsg.deliveryChannel, 'mailbox');
    },
  );

  test('mailbox: unread mail does not appear in runtime messages', () async {
    holderMessages = [
      AiMessage(
        id: 'u-1',
        role: AiRole.user,
        parts: const [AiTextPart(text: 'cli user')],
        createdAt: DateTime.fromMillisecondsSinceEpoch(1000),
      ),
    ];
    locator.emitBundle = true;

    await cubit.close();
    cubit = AiHistoryCubit(
      loader: loader,
      loadMailboxRecords: (sessionId, memberId) async => [
        LoggedMessage(
          seq: 0,
          message: const TeamMessage(
            id: 'mail-unread',
            from: TeamBus.userSenderId,
            to: 'dev',
            content: 'queued text',
          ),
          createdAt: 2000,
          read: false,
        ),
      ],
    );

    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );

    final ids = seatRuntime().messages.map((m) => m.id).toList();
    expect(ids, ['u-1']);
    expect(ids.any((id) => id.contains('mail-unread')), isFalse);
  });

  test(
    'refreshMailboxTimeline merges a newly read mailbox mail after consume',
    () async {
      holderMessages = [
        AiMessage(
          id: 'u-1',
          role: AiRole.user,
          parts: const [AiTextPart(text: 'cli user')],
          createdAt: DateTime.fromMillisecondsSinceEpoch(1000),
        ),
      ];
      locator.emitBundle = true;

      var mailboxRecords = <LoggedMessage>[];
      await cubit.close();
      cubit = AiHistoryCubit(
        loader: loader,
        loadMailboxRecords: (sessionId, memberId) async => mailboxRecords,
      );

      await cubit.load(
        session: simpleSession(),
        memberId: '',
        launchContext: launchCtx(simpleSession()),
      );
      expect(seatRuntime().messages.map((m) => m.id).toList(), ['u-1']);

      // Simulate SessionChatView's onConsumed: the Queued strip observed the
      // mail is no longer unread and asks History to refresh the merge —
      // no CLI reload involved.
      mailboxRecords = [
        LoggedMessage(
          seq: 0,
          message: const TeamMessage(
            id: 'mail-1',
            from: TeamBus.userSenderId,
            to: 'dev',
            content: 'mailbox user',
          ),
          createdAt: 2000,
          read: true,
        ),
      ];

      await cubit.refreshMailboxTimeline();

      final ids = seatRuntime().messages.map((m) => m.id).toList();
      expect(ids, ['u-1', 'mailbox:mail-1']);
      final mailboxMsg = seatRuntime().messages.last;
      expect(mailboxMsg.deliveryChannel, 'mailbox');
    },
  );

  test('refreshMailboxTimeline degrades to CLI-only when the mailbox loader '
      'throws', () async {
    holderMessages = messages(2);
    locator.emitBundle = true;

    await cubit.close();
    cubit = AiHistoryCubit(
      loader: loader,
      loadMailboxRecords: (sessionId, memberId) async =>
          throw StateError('mailbox boom'),
    );

    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );
    expect(seatRuntime().messages.map((m) => m.id).toList(), ['m-0', 'm-1']);

    await cubit.refreshMailboxTimeline();

    expect(seatRuntime().messages.map((m) => m.id).toList(), ['m-0', 'm-1']);
  });

  test('softReload with a transient empty CLI parse keeps prior CLI history '
      'and still merges a new read mailbox message (no wipe)', () async {
    holderMessages = messages(5);
    locator.emitBundle = true;

    var mailboxRecords = <LoggedMessage>[];
    await cubit.close();
    cubit = AiHistoryCubit(
      loader: loader,
      loadMailboxRecords: (sessionId, memberId) async => mailboxRecords,
    );

    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );
    expect(seatRuntime().messages, hasLength(5));

    // Transient empty CLI parse (e.g. locate() briefly finds no bundle)
    // while the mailbox now has a NEW read message not yet in the timeline.
    holderMessages = const [];
    locator.emitBundle = false;
    bumpCacheToken();
    mailboxRecords = [
      LoggedMessage(
        seq: 0,
        message: const TeamMessage(
          id: 'mail-1',
          from: TeamBus.userSenderId,
          to: 'dev',
          content: 'mailbox user',
        ),
        createdAt: 6000,
        read: true,
      ),
    ];

    await cubit.softReload();

    final ids = seatRuntime().messages.map((m) => m.id).toList();
    expect(ids, containsAll(['m-0', 'm-1', 'm-2', 'm-3', 'm-4']));
    expect(ids, contains('mailbox:mail-1'));
  });

  test('mailbox bubble survives seat reopen from mailbox loader', () async {
    holderMessages = messages(2);
    locator.emitBundle = true;

    var mailboxRecords = <LoggedMessage>[];
    await cubit.close();
    cubit = AiHistoryCubit(
      loader: loader,
      loadMailboxRecords: (sessionId, memberId) async => mailboxRecords,
    );

    final session = simpleSession();
    await cubit.load(
      session: session,
      memberId: '',
      launchContext: launchCtx(session),
    );
    expect(seatRuntime().messages.map((m) => m.id).toList(), ['m-0', 'm-1']);

    mailboxRecords = [
      LoggedMessage(
        seq: 0,
        message: const TeamMessage(
          id: 'mail-1',
          from: TeamBus.userSenderId,
          to: 'dev',
          content: 'mailbox follow-up',
        ),
        createdAt: 3000,
        read: true,
      ),
    ];
    await cubit.refreshMailboxTimeline();
    expect(seatRuntime().messages.last.id, 'mailbox:mail-1');
    expect(seatRuntime().messages.last.deliveryChannel, 'mailbox');

    cubit.clearPendings();
    await cubit.load(
      session: session,
      memberId: '',
      launchContext: launchCtx(session),
    );

    final mailboxMsg = seatRuntime().messages.firstWhere(
      (m) => m.id == 'mailbox:mail-1',
    );
    expect(mailboxMsg.deliveryChannel, 'mailbox');
    expect((mailboxMsg.parts.single as AiTextPart).text, 'mailbox follow-up');

    // Switch away then reopen same seat — rebuilds from log, not sticky.
    await cubit.load(
      session: simpleSession(id: 'other'),
      memberId: '',
      launchContext: launchCtx(simpleSession(id: 'other')),
    );
    await cubit.load(
      session: session,
      memberId: '',
      launchContext: launchCtx(session),
    );

    final reopened = seatRuntime().messages.firstWhere(
      (m) => m.id == 'mailbox:mail-1',
    );
    expect(reopened.deliveryChannel, 'mailbox');
  });

  test('mailbox: loader throwing degrades to CLI-only history', () async {
    holderMessages = messages(2);
    locator.emitBundle = true;

    await cubit.close();
    cubit = AiHistoryCubit(
      loader: loader,
      loadMailboxRecords: (sessionId, memberId) async =>
          throw StateError('mailbox boom'),
    );

    await cubit.load(
      session: simpleSession(),
      memberId: '',
      launchContext: launchCtx(simpleSession()),
    );

    expect(cubit.state.status, AiHistoryViewStatus.ready);
    expect(seatRuntime().messages.map((m) => m.id).toList(), ['m-0', 'm-1']);
  });
}

AiTranscriptBundle _dummyBundle() => const AiTranscriptBundle(
  adapterId: 'claude',
  fragments: [AiTranscriptFragment(name: 'canned.jsonl', bytes: [])],
);

class _HolderAdapter implements AiTranscriptAdapter {
  _HolderAdapter(this._messages);

  final List<AiMessage> Function() _messages;

  @override
  String get id => 'claude';

  @override
  Future<List<AiMessage>> parse(AiTranscriptBundle bundle) async =>
      List.of(_messages());
}

class _ScriptedLocator extends AiHistoryLocator {
  _ScriptedLocator()
    : super(registry: AgentCatalog.instance.executionCapabilities);

  bool emitBundle = false;
  Object? error;
  void Function()? onLocate;
  final queue = <Future<AiTranscriptBundle?>>[];

  @override
  Future<AiTranscriptBundle?> locate({
    required SessionHistoryContext ctx,
    required AgentId cli,
  }) async {
    onLocate?.call();
    if (error != null) throw error!;
    if (queue.isNotEmpty) return queue.removeAt(0);
    if (!emitBundle) return null;
    return _dummyBundle();
  }
}

List<AiMessage> _pagedHistoryMessages() => [
  for (var i = 0; i < 50; i++)
    AiMessage(
      id: 'm-$i',
      role: i == 0 ? AiRole.assistant : AiRole.user,
      parts: i == 0
          ? [
              AiToolCallPart(
                toolCallId: 'c-old',
                toolName: 'TaskCreate',
                args: {'subject': 'old-task'},
                result: {'taskId': 'task-old'},
                status: AiToolCallStatus.complete,
              ),
            ]
          : [AiTextPart(text: 'msg-$i')],
    ),
];

class _GatedParseAdapter implements AiTranscriptAdapter {
  _GatedParseAdapter(this._messages, this._gate);

  final List<AiMessage> _messages;
  final Completer<void> _gate;
  var parseCalls = 0;

  @override
  String get id => 'claude';

  @override
  Future<List<AiMessage>> parse(AiTranscriptBundle bundle) async {
    parseCalls++;
    await _gate.future;
    return List.of(_messages);
  }
}

class _FakePageReader implements AiTranscriptPageReader {
  _FakePageReader({required this.latest, required this.older, this.olderError});

  final List<AiMessage> latest;
  final List<AiMessage> older;
  final Object? olderError;
  var latestCalls = 0;
  var olderCalls = 0;

  @override
  Future<AiHistoryPage?> readLatest({
    required SessionHistoryContext ctx,
    required int limit,
  }) async {
    latestCalls++;
    return AiHistoryPage(
      messages: latest,
      hasOlder: older.isNotEmpty || olderError != null,
      nextCursor: (older.isEmpty && olderError == null)
          ? null
          : const AiHistoryCursor(
              sourceToken: 'page-token',
              offset: 0,
              lineHash: 1,
            ),
      sourceToken: 'page-token',
      rebuilt: false,
    );
  }

  @override
  Future<AiHistoryPage?> readOlder({
    required SessionHistoryContext ctx,
    required AiHistoryCursor cursor,
    required int limit,
  }) async {
    olderCalls++;
    final error = olderError;
    if (error != null) throw error;
    return AiHistoryPage(
      messages: older,
      hasOlder: false,
      nextCursor: null,
      sourceToken: 'page-token',
      rebuilt: false,
    );
  }
}
