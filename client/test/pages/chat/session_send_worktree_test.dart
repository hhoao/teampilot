import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/ai_history_cubit.dart';
import 'package:teampilot/cubits/session/session_phase.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/l10n/l10n_compat.dart';
import 'package:teampilot/pages/chat/session_history_review_messages.dart';
import 'package:teampilot/pages/chat/transcript_block_registry.dart';
import 'package:teampilot/pages/chat/worktree_launch_rows.dart';
import 'package:teampilot/services/chat/send/send_state.dart';
import 'package:teampilot/services/chat/send/send_status_resolver.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';

import '../../support/send_fixtures.dart';

final TranscriptBlockRegistry _blocks = TranscriptBlockRegistry({
  kTranscriptWorktreeStepKind: (context, entry) =>
      WorktreeLaunchRows(status: entry.payload as SendWorktreeStep),
});

Widget _harness({
  required AiHistoryState state,
  required AiThreadRuntime runtime,
  required SendState sends,
}) {
  final sendStatus = resolveSendStatus(
    sends: sends,
    phase: SessionPhase.idle,
    provisioningLabel: null,
    turnInProgress: false,
    sessionHasLeases: false,
    backgroundLabel: null,
  );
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
          blockRegistry: _blocks,
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('creating worktree shows only the worktree row', (tester) async {
    final runtime = ExternalStoreAiThreadRuntime()..setEmpty();

    await tester.pumpWidget(
      _harness(
        state: const AiHistoryState(status: AiHistoryViewStatus.empty),
        runtime: runtime,
        sends: SendState(
          transactions: [worktreeTx(SendWorktreePhase.creating)],
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(WorktreeLaunchRows), findsOneWidget);
    expect(find.text('Creating worktree'), findsOneWidget);
    expect(find.text('hello'), findsOneWidget);
    expect(find.text('Starting…'), findsNothing);
    // A creating worktree is progress under the bubble, not a system row.
    expect(
      tester.getTopLeft(find.text('hello')).dy,
      lessThan(tester.getTopLeft(find.text('Creating worktree')).dy),
    );
  });

  testWidgets('failed worktree shows the row and log without Starting', (
    tester,
  ) async {
    final runtime = ExternalStoreAiThreadRuntime()..setEmpty();
    final tx = worktreeTx(SendWorktreePhase.failed).copyWith(
      worktree: const SendWorktreeStep(
        phase: SendWorktreePhase.failed,
        log: 'fatal: boom',
      ),
    );

    await tester.pumpWidget(
      _harness(
        state: const AiHistoryState(status: AiHistoryViewStatus.empty),
        runtime: runtime,
        sends: SendState(transactions: [tx]),
      ),
    );
    await tester.pump();

    expect(find.byType(WorktreeLaunchRows), findsOneWidget);
    expect(find.text('Creating worktree'), findsOneWidget);
    expect(find.text('Starting…'), findsNothing);

    expect(find.text('fatal: boom'), findsNothing);
    await tester.tap(find.text('Creating worktree'));
    await tester.pump();
    expect(find.text('fatal: boom'), findsOneWidget);
  });

  testWidgets('landed worktree stays above the conversation', (tester) async {
    final runtime = ExternalStoreAiThreadRuntime()
      ..setMessages([
        const AiMessage(
          id: 'real-user-turn',
          role: AiRole.user,
          parts: [AiTextPart(text: 'hello')],
        ),
      ]);
    final active = worktreeTx(SendWorktreePhase.created);

    await tester.pumpWidget(
      _harness(
        state: const AiHistoryState(status: AiHistoryViewStatus.ready),
        runtime: runtime,
        sends: SendState(transactions: [active]),
      ),
    );
    await tester.pump();
    // The gated open mounts only the visible tail; scroll up to mount the
    // worktree row pinned above the conversation.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 300));
    await tester.pump();
    expect(find.text('Worktree created'), findsOneWidget);

    await tester.pumpWidget(
      _harness(
        state: const AiHistoryState(status: AiHistoryViewStatus.ready),
        runtime: runtime,
        sends: SendState(
          transactions: [active.copyWith(phase: SendPhase.landed)],
        ),
      ),
    );
    await tester.pump();
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 300));
    await tester.pump();

    expect(find.byType(WorktreeLaunchRows), findsOneWidget);
    expect(find.text('Worktree created'), findsOneWidget);
    expect(find.text('hello'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Worktree created')).dy,
      lessThan(tester.getTopLeft(find.text('hello')).dy),
    );
  });
}
