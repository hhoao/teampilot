import 'dart:async';

import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/ai_history_seat.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/session/session_phase.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/l10n/l10n_compat.dart';
import 'package:teampilot/pages/chat/send_failure_row.dart';
import 'package:teampilot/pages/chat/session_history_review_messages.dart';
import 'package:teampilot/pages/chat/transcript_block_registry.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_ports.dart';
import 'package:teampilot/services/chat/send/send_state.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';

import '../../support/post_frame_test_harness.dart';
import '../../support/send_fixtures.dart';

Widget _harness({
  required AiHistoryState state,
  required AiThreadRuntime runtime,
  required TranscriptBlockRegistry blockRegistry,
  SendState sends = const SendState(),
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
          blockRegistry: blockRegistry,
        ),
      ),
    ),
  );
}

const _intent = SendIntent(
  workspaceId: 'ws',
  sessionId: 's1',
  memberId: 'team-lead',
  text: 'hello',
  origin: SendOrigin.landing,
);

void main() {
  group('failed send bubble', () {
    testWidgets('renders the prompt, per-failure copy, and retry', (
      tester,
    ) async {
      String? retried;
      final registry = TranscriptBlockRegistry({
        kTranscriptSendFailureKind: (context, entry) {
          final tx = entry.payload as SendTransaction;
          return SendFailureRow(
            tx: tx,
            onRetry: () => retried = tx.id,
          );
        },
      });
      final tx = failedTx('retry me', SendFailureCode.delivery);

      await tester.pumpWidget(
        _harness(
          state: const AiHistoryState(status: AiHistoryViewStatus.empty),
          runtime: ExternalStoreAiThreadRuntime()..setEmpty(),
          blockRegistry: registry,
          sends: SendState(transactions: [tx]),
        ),
      );
      await tester.pump();

      expect(find.text('retry me'), findsOneWidget);
      expect(find.text('Could not deliver the message'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(retried, tx.id);
    });

    testWidgets('each failure code maps to its own copy', (tester) async {
      final cases = <(SendFailureCode, String)>[
        (SendFailureCode.journalWrite, 'Could not record the message'),
        (SendFailureCode.sessionOpen, 'Could not open the conversation'),
        (SendFailureCode.worktree, 'Could not create the worktree'),
        (SendFailureCode.connect, 'Could not start the agent'),
        (SendFailureCode.delivery, 'Could not deliver the message'),
        (SendFailureCode.interrupted, 'The app interrupted this send'),
      ];
      final registry = TranscriptBlockRegistry({
        kTranscriptSendFailureKind: (context, entry) => SendFailureRow(
          tx: entry.payload as SendTransaction,
          onRetry: () {},
        ),
      });

      for (final (code, copy) in cases) {
        await tester.pumpWidget(
          _harness(
            state: const AiHistoryState(status: AiHistoryViewStatus.empty),
            runtime: ExternalStoreAiThreadRuntime()..setEmpty(),
            blockRegistry: registry,
            sends: SendState(
              transactions: [failedTx('prompt text', code)],
            ),
          ),
        );
        await tester.pump();
        expect(find.text(copy), findsOneWidget, reason: 'code $code');
      }
    });

    testWidgets('a null failure falls back to the generic copy', (
      tester,
    ) async {
      final registry = TranscriptBlockRegistry({
        kTranscriptSendFailureKind: (context, entry) => SendFailureRow(
          tx: entry.payload as SendTransaction,
          onRetry: () {},
        ),
      });

      await tester.pumpWidget(
        _harness(
          state: const AiHistoryState(status: AiHistoryViewStatus.empty),
          runtime: ExternalStoreAiThreadRuntime()..setEmpty(),
          blockRegistry: registry,
          sends: SendState(transactions: [failedTx('prompt text')]),
        ),
      );
      await tester.pump();

      expect(find.text('Send did not complete'), findsOneWidget);
    });
  });

  group('ChatCubit send retry and stop', () {
    late ChatCubit cubit;

    setUp(() {
      setUpTestAppStorage();
      cubit = testChatCubit(executableResolver: () => 'true');
    });

    tearDown(() async {
      await cubit.close();
      tearDownTestAppStorage();
    });

    test('retry reuses the ports recorded by beginSend', () async {
      final session = _CountingFailSession();
      final tx = cubit.beginSend(
        _intent,
        SendPorts(
          session: session,
          channel: _NoopChannel(),
          transcript: _NoopTranscript(),
        ),
      );
      expect(await cubit.awaitSendSettled('s1', tx.id), SendPhase.failed);
      expect(session.connects, 1);

      // No ports passed: the cubit must fall back to the recorded set.
      cubit.retrySend('s1', tx.id);
      expect(await cubit.awaitSendSettled('s1', tx.id), SendPhase.failed);
      expect(session.connects, 2);
    });

    test('retry uses fallback ports for a recovered row', () async {
      final pod = cubit.ensurePodRuntime('s1', workspaceId: 'ws');
      final tx = failedTx('recovered', SendFailureCode.interrupted);
      pod.sendStore!.upsert(tx);

      final session = _CountingFailSession();
      cubit.retrySend(
        's1',
        tx.id,
        ports: SendPorts(
          session: session,
          channel: _NoopChannel(),
          transcript: _NoopTranscript(),
        ),
      );

      expect(await cubit.awaitSendSettled('s1', tx.id), SendPhase.failed);
      expect(session.connects, 1);
    });

    test('retry without recorded or fallback ports is a no-op', () async {
      final pod = cubit.ensurePodRuntime('s1', workspaceId: 'ws');
      final tx = failedTx('recovered');
      pod.sendStore!.upsert(tx);

      cubit.retrySend('s1', tx.id);

      await Future<void>.delayed(Duration.zero);
      expect(cubit.podFor('s1')!.phase, SessionPhase.idle);
      expect(pod.sendStore!.state.byId(tx.id)!.phase, SendPhase.failed);
    });

    test('cancelSend drops the in-flight row and returns to idle', () async {
      final session = _BlockingSession();
      final tx = cubit.beginSend(
        _intent,
        SendPorts(
          session: session,
          channel: _NoopChannel(),
          transcript: _NoopTranscript(),
        ),
      );
      expect(cubit.podFor('s1')!.sends.byId(tx.id), isNotNull);

      cubit.cancelSend('s1', tx.id);

      expect(cubit.podFor('s1')!.sends.byId(tx.id), isNull);
      expect(cubit.podFor('s1')!.phase, SessionPhase.idle);

      session.release();
      await Future<void>.delayed(Duration.zero);
    });
  });
}

class _CountingFailSession implements SendSessionPort {
  int connects = 0;

  @override
  Future<void> ensureSession(SendTransaction tx) async {}

  @override
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {
    connects++;
    throw StateError('connect failed');
  }
}

class _BlockingSession implements SendSessionPort {
  final _gate = Completer<void>();

  void release() {
    if (!_gate.isCompleted) _gate.complete();
  }

  @override
  Future<void> ensureSession(SendTransaction tx) => _gate.future;

  @override
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {}
}

class _NoopChannel implements SendChannel {
  @override
  SendChannelKind get kind => SendChannelKind.acp;

  @override
  Future<SendChannelResult> deliver(SendTransaction tx) async =>
      const SendChannelResult(accepted: true);
}

class _NoopTranscript implements SendTranscriptPort {
  @override
  Future<bool> awaitLanded(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async => false;

  @override
  Future<bool> hasLanded(SendTransaction tx) async => false;
}
