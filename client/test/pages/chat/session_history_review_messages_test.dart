import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teampilot/cubits/ai_history_cubit.dart';
import 'package:teampilot/cubits/layout_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/failed_message_record.dart';
import 'package:teampilot/models/session_live_status.dart';
import 'package:teampilot/pages/chat/session_history_review_messages.dart';
import 'package:teampilot/pages/chat/send_failure_row.dart';
import 'package:teampilot/pages/chat/worktree_launch_rows.dart';
import 'package:teampilot/pages/chat/session_history_live_chrome.dart';
import 'package:teampilot/pages/chat/session_history_thread.dart';
import 'package:teampilot/pages/chat/transcript_block_registry.dart';
import 'package:teampilot/repositories/layout_repository.dart';
import 'package:teampilot/services/chat/send/send_state.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

import '../../support/send_fixtures.dart';

final TranscriptBlockRegistry _testBlocks = TranscriptBlockRegistry({
  kTranscriptWorktreeStepKind: (context, entry) =>
      WorktreeLaunchRows(status: entry.payload as SendWorktreeStep),
  kTranscriptSendFailureKind: (context, entry) =>
      SendFailureRow(tx: entry.payload as SendTransaction, onRetry: () {}),
});

Widget _harness({
  required AiHistoryState state,
  required AiThreadRuntime runtime,
  Map<String, FailedMessageStatus> pendingDeliveryStatuses = const {},
  ValueChanged<String>? onRetryFailedMessage,
  SendState sends = const SendState(),
  SessionLiveStatus sendStatus = const NoSessionLiveStatus(),
  SessionHistoryLiveChrome liveChrome = SessionHistoryLiveChrome.none,
  String? provisioningLabel,
  bool historyLoadDeferred = false,
}) {
  return MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    locale: const Locale('en'),
    theme: ThemeData(extensions: [AiMessageTheme.test()]),
    home: Scaffold(
      body: SizedBox(
        width: 600,
        height: 400,
        child: SessionHistoryReviewMessages(
          state: state,
          runtime: runtime,
          onRetry: () {},
          onLoadOlder: () async {},
          sends: sends,
          sendStatus: sendStatus,
          pendingDeliveryStatuses: pendingDeliveryStatuses,
          onRetryFailedMessage: onRetryFailedMessage,
          liveChrome: liveChrome,
          provisioningLabel: provisioningLabel,
          historyLoadDeferred: historyLoadDeferred,
          blockRegistry: _testBlocks,
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('softReloadError strip visible on ready without wiping thread', (
    tester,
  ) async {
    final runtime = ExternalStoreAiThreadRuntime()
      ..setMessages([
        const AiMessage(
          id: 'm1',
          role: AiRole.user,
          parts: [AiTextPart(text: 'kept message')],
        ),
      ]);

    await tester.pumpWidget(
      _harness(
        state: const AiHistoryState(
          status: AiHistoryViewStatus.ready,
          totalMessageCount: 1,
          softReloadError: 'parse blew up',
        ),
        runtime: runtime,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(kSessionHistorySoftReloadErrorKey), findsOneWidget);
    expect(find.byType(SessionHistoryThread), findsOneWidget);
    expect(find.text('kept message'), findsOneWidget);
    expect(find.textContaining("Couldn't refresh"), findsOneWidget);
  });

  testWidgets('empty status with pending runtime messages shows thread', (
    tester,
  ) async {
    final runtime = ExternalStoreAiThreadRuntime()
      ..setMessages([
        const AiMessage(
          id: 'pending:abc',
          role: AiRole.user,
          parts: [AiTextPart(text: 'optimistic continue')],
        ),
      ]);

    await tester.pumpWidget(
      _harness(
        state: const AiHistoryState(status: AiHistoryViewStatus.empty),
        runtime: runtime,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No prior messages for this member yet.'), findsNothing);
    expect(find.byType(SessionHistoryThread), findsOneWidget);
    expect(find.text('optimistic continue'), findsOneWidget);
  });

  testWidgets(
    'empty and loading panes keep a failed worktree row after the prompt is cleared',
    (tester) async {
      // ACP failure returns before connect, then clearPendingLandingPrompt
      // drops the synthetic bubble and leaves no runtime message. The create
      // row still has to stay, including its expandable git log.
      final runtime = ExternalStoreAiThreadRuntime()..setEmpty();
      final tx = worktreeTx(SendWorktreePhase.failed).copyWith(
        worktree: const SendWorktreeStep(
          phase: SendWorktreePhase.failed,
          log: 'fatal: boom',
        ),
      );
      final sends = SendState(transactions: [tx]);

      Future<void> show(AiHistoryState state) async {
        await tester.pumpWidget(
          _harness(state: state, runtime: runtime, sends: sends),
        );
        await tester.pump();
      }

      await show(const AiHistoryState(status: AiHistoryViewStatus.empty));
      expect(find.byType(SessionHistoryThread), findsOneWidget);
      expect(find.text('Creating worktree'), findsOneWidget);
      expect(find.text('No prior messages for this member yet.'), findsNothing);
      expect(find.text('fatal: boom'), findsNothing);
      await tester.tap(find.text('Creating worktree'));
      await tester.pump();
      expect(find.text('fatal: boom'), findsOneWidget);

      await show(const AiHistoryState(status: AiHistoryViewStatus.loading));
      expect(find.byType(SessionHistoryThread), findsOneWidget);
      expect(find.text('Creating worktree'), findsOneWidget);
      expect(find.text('Loading conversation history…'), findsNothing);
    },
  );

  testWidgets('ready status with an empty runtime is never a blank pane', (
    tester,
  ) async {
    // A dropped pending / cleared window can leave status=ready with nothing to
    // paint. Mounting the thread anyway rendered an empty scroll view — a blank
    // chat area with only the composer below.
    final runtime = ExternalStoreAiThreadRuntime();

    await tester.pumpWidget(
      _harness(
        state: const AiHistoryState(status: AiHistoryViewStatus.ready),
        runtime: runtime,
      ),
    );
    await tester.pump();

    expect(find.byType(SessionHistoryThread), findsNothing);
    expect(find.text('No prior messages for this member yet.'), findsOneWidget);
  });

  testWidgets('a hot seat that has never loaded shows loading, not empty', (
    tester,
  ) async {
    final runtime = ExternalStoreAiThreadRuntime();
    await tester.pumpWidget(
      _harness(
        state: const AiHistoryState(
          status: AiHistoryViewStatus.empty,
          hasLoadedOnce: false,
        ),
        runtime: runtime,
      ),
    );
    await tester.pump();

    expect(find.text('Loading conversation history…'), findsOneWidget);
    expect(find.text('No prior messages for this member yet.'), findsNothing);
  });

  testWidgets('a deferred cold seat keeps its empty pane', (tester) async {
    final runtime = ExternalStoreAiThreadRuntime();
    await tester.pumpWidget(
      _harness(
        state: const AiHistoryState(
          status: AiHistoryViewStatus.empty,
          hasLoadedOnce: false,
        ),
        runtime: runtime,
        historyLoadDeferred: true,
      ),
    );
    await tester.pump();

    expect(find.text('Loading conversation history…'), findsNothing);
    expect(find.text('No prior messages for this member yet.'), findsOneWidget);
  });

  testWidgets(
    'empty history with an active send paints the bubble and Starting on the first pump',
    (tester) async {
      final runtime = ExternalStoreAiThreadRuntime();
      await tester.pumpWidget(
        _harness(
          state: const AiHistoryState(status: AiHistoryViewStatus.empty),
          runtime: runtime,
          sends: SendState(transactions: [activeTx()]),
          sendStatus: const SessionStartingStatus(),
        ),
      );
      await tester.pump();

      expect(find.text('hello'), findsOneWidget);
      expect(find.text('Starting…'), findsOneWidget);
      expect(find.text('No prior messages for this member yet.'), findsNothing);
    },
  );

  testWidgets(
    'a failed send suppresses the footer even when chrome would run',
    (tester) async {
      final runtime = ExternalStoreAiThreadRuntime();
      await tester.pumpWidget(
        _harness(
          state: const AiHistoryState(status: AiHistoryViewStatus.empty),
          runtime: runtime,
          sends: SendState(transactions: [failedTx('failed hello')]),
          liveChrome: SessionHistoryLiveChrome.running,
        ),
      );
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }

      expect(find.text('failed hello'), findsOneWidget);
      expect(find.byKey(kSessionHistoryRunningFooterKey), findsNothing);
      expect(find.text('Running…'), findsNothing);
      expect(find.text('Starting…'), findsNothing);
    },
  );

  testWidgets(
    'landing prompt paints the user bubble plus the Starting footer',
    (tester) async {
      // Landing create+send: the seat has no transcript yet, but the user turn
      // must already read like a normal chat (bubble + "Starting…"), never the
      // empty-history pane.
      final runtime = ExternalStoreAiThreadRuntime()..setEmpty();

      await tester.pumpWidget(
        _harness(
          state: const AiHistoryState(status: AiHistoryViewStatus.empty),
          runtime: runtime,
          sends: SendState(transactions: [activeTx('landing hello')]),
          sendStatus: const SessionStartingStatus(),
        ),
      );
      // The Starting footer spins forever; settle on fixed frames.
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }

      expect(find.text('landing hello'), findsOneWidget);
      expect(find.byKey(kSessionHistoryRunningFooterKey), findsOneWidget);
      expect(find.text('Starting…'), findsOneWidget);
      expect(find.text('No prior messages for this member yet.'), findsNothing);
      expect(find.text('Loading conversation history…'), findsNothing);
    },
  );

  testWidgets('forwards provisioningLabel to the running footer', (
    tester,
  ) async {
    final runtime = ExternalStoreAiThreadRuntime()..setEmpty();

    await tester.pumpWidget(
      _harness(
        state: const AiHistoryState(status: AiHistoryViewStatus.empty),
        runtime: runtime,
        // A send bubble is what mounts the thread (and its running footer);
        // the status itself comes from the non-send fallback path.
        sends: SendState(transactions: [activeTx('landing hello')]),
        provisioningLabel: 'Preparing remote environment…',
      ),
    );
    // The Starting footer spins forever; settle on fixed frames.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    expect(find.byKey(kSessionHistoryRunningFooterKey), findsOneWidget);
    expect(find.text('Preparing remote environment…'), findsOneWidget);
    expect(find.text('Starting…'), findsNothing);
  });

  testWidgets('runtime user turn replaces the synthetic landing bubble', (
    tester,
  ) async {
    // ACP `sendPrompt` / hydrated PTY pending: the runtime now owns the same
    // text, so the synthetic bubble must drop instead of painting twice.
    final runtime = ExternalStoreAiThreadRuntime()
      ..setMessages([
        const AiMessage(
          id: 'real-user-turn',
          role: AiRole.user,
          parts: [AiTextPart(text: 'landing hello')],
        ),
      ]);

    await tester.pumpWidget(
      _harness(
        state: const AiHistoryState(status: AiHistoryViewStatus.empty),
        runtime: runtime,
        sends: SendState(transactions: [activeTx('landing hello')]),
        sendStatus: const SessionStartingStatus(),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    expect(find.text('landing hello'), findsOneWidget);
  });

  testWidgets('pending delivery status does not show inline labels', (
    tester,
  ) async {
    final runtime = ExternalStoreAiThreadRuntime()
      ..setMessages([
        const AiMessage(
          id: 'pending:failed',
          role: AiRole.user,
          parts: [AiTextPart(text: 'recover me')],
        ),
      ]);

    await tester.pumpWidget(
      _harness(
        state: const AiHistoryState(status: AiHistoryViewStatus.ready),
        runtime: runtime,
        pendingDeliveryStatuses: const {
          'pending:failed': FailedMessageStatus.failed,
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('recover me'), findsOneWidget);
    expect(find.text('Failed'), findsNothing);
    expect(find.text('Sending'), findsNothing);
  });

  testWidgets('failed bubble exposes retry in the action bar', (tester) async {
    String? retryId;
    final runtime = ExternalStoreAiThreadRuntime()
      ..setMessages([
        const AiMessage(
          id: 'pending:failed',
          role: AiRole.user,
          parts: [AiTextPart(text: 'recover me')],
        ),
      ]);

    await tester.pumpWidget(
      _harness(
        state: const AiHistoryState(status: AiHistoryViewStatus.ready),
        runtime: runtime,
        pendingDeliveryStatuses: const {
          'pending:failed': FailedMessageStatus.failed,
        },
        onRetryFailedMessage: (id) => retryId = id,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.refresh_rounded));

    expect(retryId, 'pending:failed');
  });

  testWidgets('default prefs fold read but keep subagent standalone', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final cubit = LayoutCubit(repository: LayoutRepository(prefs));
    await cubit.load();
    final foldCategories = cubit.state.preferences.foldToolCallCategories;

    final runtime = ExternalStoreAiThreadRuntime()
      ..setMessages([
        AiMessage(
          id: 'm1',
          role: AiRole.assistant,
          parts: [
            const AiReasoningPart(text: 'r'),
            // Note: parts are constructed directly without the annotation
            // pipeline — categories must be explicit, otherwise the default
            // `other` breaks the fold predicate (Read would render standalone).
            AiToolCallPart(
              toolCallId: '1',
              toolName: 'Read',
              category: AiToolCallCategory.read,
            ),
            AiToolCallPart(
              toolCallId: '2',
              toolName: 'Task',
              category: AiToolCallCategory.subagent,
            ),
          ],
        ),
      ]);

    // Mirror SessionChatMessageArea's assembly: the scope predicate comes from
    // LayoutCubit preferences (the real wiring lives in the message area's
    // inner Stack, which the harness tree cannot see).
    final child = AiToolCallFoldScope(
      shouldFold: (part) => foldCategories.contains(part.category),
      child: _harness(
        state: const AiHistoryState(
          status: AiHistoryViewStatus.ready,
          totalMessageCount: 1,
        ),
        runtime: runtime,
      ),
    );
    await tester.pumpWidget(BlocProvider.value(value: cubit, child: child));
    await tester.pumpAndSettle();

    // Exactly one chain head (reasoning + Read folded in).
    expect(find.textContaining('Explored 1 file'), findsOneWidget);
    // Subagent (not folded) stays standalone and visible.
    expect(find.textContaining('Subagent'), findsWidgets);

    // History review opens with the tip chain folded; expanding it must show
    // the folded Read row *inside* the chain, while the unfolded Task stays
    // outside.
    await tester.tap(find.textContaining('Explored 1 file'));
    await tester.pumpAndSettle();

    final chain = find.byType(AiChainOfThoughtView);
    expect(
      find.descendant(of: chain, matching: find.textContaining('Read')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: chain, matching: find.textContaining('Subagent')),
      findsNothing,
    );
  });

  testWidgets('worktree step renders with the pending prompt', (tester) async {
    final runtime = ExternalStoreAiThreadRuntime()..setEmpty();
    await tester.pumpWidget(
      _harness(
        state: const AiHistoryState(status: AiHistoryViewStatus.empty),
        runtime: runtime,
        sends: SendState(transactions: [worktreeTx(SendWorktreePhase.created)]),
      ),
    );
    await tester.pump();

    expect(find.text('Worktree created'), findsOneWidget);
    expect(find.text('hello'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('hello')).dy,
      lessThan(tester.getTopLeft(find.text('Worktree created')).dy),
    );
  });

  testWidgets('worktree task start shows Starting below the prompt', (
    tester,
  ) async {
    final runtime = ExternalStoreAiThreadRuntime()..setEmpty();
    await tester.pumpWidget(
      _harness(
        state: const AiHistoryState(status: AiHistoryViewStatus.empty),
        runtime: runtime,
        sends: SendState(transactions: [worktreeTx(SendWorktreePhase.created)]),
        sendStatus: const SessionStartingStatus(),
      ),
    );
    await tester.pump();

    expect(find.text('hello'), findsOneWidget);
    expect(find.text('Starting…'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('hello')).dy,
      lessThan(tester.getTopLeft(find.text('Starting…')).dy),
    );
  });

  testWidgets('worktree task start replaces the generic running footer', (
    tester,
  ) async {
    final runtime = ExternalStoreAiThreadRuntime()..setEmpty();
    await tester.pumpWidget(
      _harness(
        state: const AiHistoryState(status: AiHistoryViewStatus.empty),
        runtime: runtime,
        sends: SendState(transactions: [worktreeTx(SendWorktreePhase.created)]),
        liveChrome: SessionHistoryLiveChrome.running,
        sendStatus: const SessionStartingStatus(),
      ),
    );
    await tester.pump();

    expect(find.text('Starting…'), findsOneWidget);
    expect(find.text('Running…'), findsNothing);
  });
}
