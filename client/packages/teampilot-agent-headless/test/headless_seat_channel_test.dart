import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_headless/teampilot_agent_headless.dart';
import 'package:test/test.dart';

import 'support/headless_byte_channel.dart';

void main() {
  test(
    'writes one UTF-8 prompt, half-closes stdin, and completes on exit',
    () async {
      final byteChannel = HeadlessByteChannel();
      final seat = _seat(byteChannel);
      final signals = _watch(seat);
      final output = <HeadlessOutput>[];
      seat.output.listen(output.add);

      await _waitFor(() => signals.isNotEmpty);
      expect(signals.single, isA<SeatReadySignal>());
      final receipt = await seat.submit(_submission('你好'));
      expect(receipt.status, SeatSubmissionStatus.submitted);
      expect(utf8.decode(byteChannel.written.single), '你好');
      expect(byteChannel.closeInputCalls, 1);

      byteChannel.emitStdout(utf8.encode('answer\n'));
      await byteChannel.finish(0);
      await _waitFor(() => signals.last is SeatClosedSignal);

      expect(signals.map((signal) => signal.runtimeType).toList(), [
        SeatReadySignal,
        PromptAcknowledgedSignal,
        TurnStartedSignal,
        TurnCompletedSignal,
        SeatClosedSignal,
      ]);
      expect(output.single.line, 'answer');
      expect(
        seat.result,
        const HeadlessResult(
          text: 'answer',
          rawStdout: 'answer\n',
          stderr: '',
          exitCode: 0,
        ),
      );
      expect(byteChannel.closeCalls, 1);
      expect(byteChannel.hasListeners, isFalse);
    },
  );

  test('argv prompt delivery closes stdin without writing it', () async {
    final byteChannel = HeadlessByteChannel();
    final seat = HeadlessSeatChannel(
      byteChannel: byteChannel,
      decoder: const RawHeadlessOutputDecoder(),
      config: const HeadlessProtocolConfig(promptViaStdin: false),
    );
    final signals = _watch(seat);

    final receipt = await seat.submit(_submission('already-in-argv'));

    expect(receipt.status, SeatSubmissionStatus.submitted);
    expect(byteChannel.written, isEmpty);
    expect(byteChannel.closeInputCalls, 1);
    byteChannel.emitStdout(utf8.encode('answer\n'));
    await byteChannel.finish(0);
    await _waitFor(() => signals.last is SeatClosedSignal);
    expect(signals.whereType<TurnCompletedSignal>(), hasLength(1));
  });

  test('successful finalization waits for stdin half-close', () async {
    final byteChannel = HeadlessByteChannel()
      ..closeInputGate = Completer<void>();
    final seat = _seat(byteChannel);
    final signals = _watch(seat);

    final receiptFuture = seat.submit(_submission('prompt'));
    await _waitFor(() => byteChannel.closeInputCalls == 1);
    await byteChannel.finish(0);
    await Future<void>.delayed(Duration.zero);

    expect(signals.whereType<TurnCompletedSignal>(), isEmpty);
    expect(signals.last, isA<SeatReadySignal>());

    byteChannel.closeInputGate!.complete();
    final receipt = await receiptFuture;
    expect(receipt.status, SeatSubmissionStatus.submitted);
    await _waitFor(() => signals.last is SeatClosedSignal);
    expect(signals.whereType<TurnCompletedSignal>(), hasLength(1));
  });

  test('decodes split UTF-8 and CRLF without inventing a blank line', () async {
    final byteChannel = HeadlessByteChannel();
    final seat = _seat(byteChannel);
    _watch(seat);
    final output = <HeadlessOutput>[];
    seat.output.listen(output.add);
    await seat.submit(_submission('prompt'));

    final bytes = utf8.encode('你\r\n\nlast');
    final split = bytes.indexOf(0xe4) + 1;
    byteChannel.emitStdout(bytes.sublist(0, split));
    byteChannel.emitStdout(bytes.sublist(split, split + 1));
    byteChannel.emitStdout(bytes.sublist(split + 1));
    await byteChannel.finish(0);
    await _waitFor(() => seat.result != null);

    expect(output.map((event) => event.line).toList(), ['你', '', 'last']);
    expect(seat.result?.rawStdout, '你\r\n\nlast');
  });

  test(
    'decodes a dense chunk of lines and a trailing carriage return',
    () async {
      final byteChannel = HeadlessByteChannel();
      final seat = _seat(byteChannel);
      _watch(seat);
      final output = <HeadlessOutput>[];
      seat.output.listen(output.add);
      await seat.submit(_submission('prompt'));

      final lines = List.generate(4096, (index) => 'line $index');
      final text = '${lines.join('\r\n')}\r';
      byteChannel.emitStdout(utf8.encode(text));
      await byteChannel.finish(0);
      await _waitFor(() => output.length == lines.length);

      expect(output.map((event) => event.line).toList(), lines);
      expect(seat.result?.rawStdout, text);
    },
  );

  test('tolerates malformed UTF-8 and flushes an unterminated line', () async {
    final byteChannel = HeadlessByteChannel();
    final seat = _seat(byteChannel);
    _watch(seat);
    final output = <HeadlessOutput>[];
    seat.output.listen(output.add);
    await seat.submit(_submission('prompt'));

    byteChannel.emitStdout([0x61, 0xff, 0x62]);
    await byteChannel.finish(0);
    await _waitFor(() => seat.result != null);

    expect(output.single.line, 'a\uFFFDb');
    expect(seat.result?.text, 'a\uFFFDb');
  });

  test('terminal decoder result takes precedence over raw stdout', () async {
    final byteChannel = HeadlessByteChannel();
    final seat = HeadlessSeatChannel(
      byteChannel: byteChannel,
      decoder: _ResultDecoder(),
    );
    _watch(seat);
    await seat.submit(_submission('prompt'));

    byteChannel.emitStdout(utf8.encode('{"type":"result","result":"final"}\n'));
    await byteChannel.finish(0);
    await _waitFor(() => seat.result != null);

    expect(seat.result?.text, 'final');
    expect(seat.result?.rawStdout, '{"type":"result","result":"final"}\n');
  });

  test(
    'explicit empty terminal result takes precedence over raw stdout',
    () async {
      final byteChannel = HeadlessByteChannel();
      final seat = HeadlessSeatChannel(
        byteChannel: byteChannel,
        decoder: _ResultDecoder(resultText: ''),
      );
      _watch(seat);
      await seat.submit(_submission('prompt'));

      byteChannel.emitStdout(utf8.encode('{"type":"result","result":""}\n'));
      await byteChannel.finish(0);
      await _waitFor(() => seat.result != null);

      expect(seat.result?.text, isEmpty);
      expect(seat.result?.rawStdout, '{"type":"result","result":""}\n');
    },
  );

  test('silent successful exit acknowledges and completes the turn', () async {
    final byteChannel = HeadlessByteChannel();
    final seat = _seat(byteChannel);
    final signals = _watch(seat);
    await seat.submit(_submission('prompt'));

    await byteChannel.finish(0);
    await _waitFor(() => signals.last is SeatClosedSignal);

    expect(signals.map((signal) => signal.runtimeType).toList(), [
      SeatReadySignal,
      PromptAcknowledgedSignal,
      TurnStartedSignal,
      TurnCompletedSignal,
      SeatClosedSignal,
    ]);
    expect(seat.result?.text, isEmpty);
  });

  test('second prompt fails instead of queueing behind closed stdin', () async {
    final byteChannel = HeadlessByteChannel();
    final seat = _seat(byteChannel);
    _watch(seat);

    await seat.submit(_submission('first'));
    final second = await seat.submit(_submission('second'));

    expect(second.status, SeatSubmissionStatus.failed);
    expect(second.message, contains('exactly one'));
    expect(byteChannel.written, hasLength(1));
    await byteChannel.finish(0);
  });

  test(
    'empty prompt fails without writing or consuming the one-shot',
    () async {
      final byteChannel = HeadlessByteChannel();
      final seat = _seat(byteChannel);
      _watch(seat);

      final receipt = await seat.submit(_submission('   '));

      expect(receipt.status, SeatSubmissionStatus.failed);
      expect(byteChannel.written, isEmpty);
      expect(byteChannel.closeInputCalls, 0);
      await seat.close();
    },
  );

  test('non-zero exit fails with stderr before stdout', () async {
    final byteChannel = HeadlessByteChannel();
    final seat = _seat(byteChannel);
    final signals = _watch(seat);
    await seat.submit(_submission('prompt'));

    byteChannel.emitStdout(utf8.encode('stdout detail\n'));
    byteChannel.emitStderr(utf8.encode(' stderr detail \n'));
    await byteChannel.finish(7);
    await _waitFor(() => signals.last is SeatClosedSignal);

    final failed = signals.whereType<TurnFailedSignal>().single;
    expect(failed.message, 'stderr detail');
    expect(seat.result, isNull);
  });

  test('non-zero exit falls back to stdout then exit code', () async {
    final byteChannel = HeadlessByteChannel();
    final seat = _seat(byteChannel);
    final signals = _watch(seat);
    await seat.submit(_submission('prompt'));
    byteChannel.emitStdout(utf8.encode('stdout detail\n'));
    await byteChannel.finish(2);
    await _waitFor(() => signals.last is SeatClosedSignal);
    expect(
      signals.whereType<TurnFailedSignal>().single.message,
      'stdout detail',
    );

    final silentByteChannel = HeadlessByteChannel();
    final silentSeat = _seat(silentByteChannel);
    final silentSignals = _watch(silentSeat);
    await silentSeat.submit(_submission('prompt'));
    await silentByteChannel.finish(3);
    await _waitFor(() => silentSignals.last is SeatClosedSignal);
    expect(
      silentSignals.whereType<TurnFailedSignal>().single.message,
      contains('code 3'),
    );
  });

  test('active cancellation emits cancelled before seat closure', () async {
    final byteChannel = HeadlessByteChannel();
    final seat = _seat(byteChannel);
    final signals = _watch(seat);
    await seat.submit(_submission('prompt'));

    await seat.cancel(const SeatCancelRequest(deliveryId: 'd1'));

    expect(signals.map((signal) => signal.runtimeType).toList(), [
      SeatReadySignal,
      TurnCancelledSignal,
      SeatClosedSignal,
    ]);
    expect(byteChannel.closeCalls, 1);
    await seat.cancel(const SeatCancelRequest(deliveryId: 'd1'));
    expect(signals, hasLength(3));
  });

  test('mismatched cancellation leaves the active run untouched', () async {
    final byteChannel = HeadlessByteChannel();
    final seat = _seat(byteChannel);
    final signals = _watch(seat);
    await seat.submit(_submission('prompt'));

    await seat.cancel(const SeatCancelRequest(deliveryId: 'other'));
    expect(signals.single, isA<SeatReadySignal>());
    expect(byteChannel.closeCalls, 0);

    await byteChannel.finish(0);
    await _waitFor(() => signals.last is SeatClosedSignal);
  });

  test('timeout fails the active turn and releases the channel', () {
    fakeAsync((async) {
      final byteChannel = HeadlessByteChannel();
      final seat = HeadlessSeatChannel(
        byteChannel: byteChannel,
        decoder: const RawHeadlessOutputDecoder(),
        config: const HeadlessProtocolConfig(timeout: Duration(seconds: 1)),
      );
      final signals = <SeatSignal>[];
      seat.signals.listen(signals.add);

      unawaited(seat.submit(_submission('prompt')));
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 1));
      async.flushMicrotasks();
      async.elapse(Duration.zero);
      async.flushMicrotasks();

      expect(signals.last, isA<SeatClosedSignal>());
      expect(
        signals.whereType<TurnFailedSignal>().single.message,
        contains('timed out'),
      );
      expect(byteChannel.closeCalls, 1);
      expect(byteChannel.hasListeners, isFalse);
    });
  });

  test('write failure fails the turn and closes the seat', () async {
    final byteChannel = HeadlessByteChannel()..writeError = StateError('write');
    final seat = _seat(byteChannel);
    final signals = _watch(seat);

    final receipt = await seat.submit(_submission('prompt'));

    expect(receipt.status, SeatSubmissionStatus.failed);
    expect(
      signals.whereType<TurnFailedSignal>().single.message,
      contains('write'),
    );
    expect(signals.last, isA<SeatClosedSignal>());
  });

  test('stdin half-close failure fails the turn and closes the seat', () async {
    final byteChannel = HeadlessByteChannel()
      ..closeInputError = StateError('half-close');
    final seat = _seat(byteChannel);
    final signals = _watch(seat);

    final receipt = await seat.submit(_submission('prompt'));

    expect(receipt.status, SeatSubmissionStatus.failed);
    expect(
      signals.whereType<TurnFailedSignal>().single.message,
      contains('half-close'),
    );
    expect(signals.last, isA<SeatClosedSignal>());
  });

  test('stdout decoder failure fails the active turn', () async {
    final byteChannel = HeadlessByteChannel();
    final seat = HeadlessSeatChannel(
      byteChannel: byteChannel,
      decoder: _ThrowingDecoder(),
    );
    final signals = _watch(seat);
    await seat.submit(_submission('prompt'));

    byteChannel.emitStdout(utf8.encode('bad\n'));
    await _waitFor(() => signals.last is SeatClosedSignal);

    expect(
      signals.whereType<TurnFailedSignal>().single.message,
      contains('decoding failed'),
    );
  });

  test('result finalization failure fails the active turn', () async {
    final byteChannel = HeadlessByteChannel();
    final seat = HeadlessSeatChannel(
      byteChannel: byteChannel,
      decoder: _ThrowingFinalizeDecoder(),
    );
    final signals = _watch(seat);
    await seat.submit(_submission('prompt'));

    await byteChannel.finish(0);
    await _waitFor(() => signals.last is SeatClosedSignal);

    expect(
      signals.whereType<TurnFailedSignal>().single.message,
      contains('result decoding failed'),
    );
  });

  test(
    'stdout, stderr, and exit errors fail without duplicate terminals',
    () async {
      for (final failure in ['stdout', 'stderr', 'exit']) {
        final byteChannel = HeadlessByteChannel();
        final seat = _seat(byteChannel);
        final signals = _watch(seat);
        await seat.submit(_submission('prompt'));

        switch (failure) {
          case 'stdout':
            byteChannel.failStdout(StateError('stdout'));
          case 'stderr':
            byteChannel.failStderr(StateError('stderr'));
          case 'exit':
            byteChannel.failExit(StateError('exit'));
        }
        await _waitFor(() => signals.last is SeatClosedSignal);
        await byteChannel.finish(0);

        expect(signals.whereType<TurnFailedSignal>(), hasLength(1));
        expect(signals.whereType<SeatClosedSignal>(), hasLength(1));
        expect(
          signals.whereType<TurnFailedSignal>().single.message,
          contains(failure),
        );
      }
    },
  );

  test('close does not wait for paused broadcast subscribers', () async {
    final byteChannel = HeadlessByteChannel();
    final seat = _seat(byteChannel);
    final signalSubscription = seat.signals.listen((_) {})..pause();
    final eventSubscription = seat.events.listen((_) {})..pause();
    final outputSubscription = seat.output.listen((_) {})..pause();
    addTearDown(() async {
      await signalSubscription.cancel();
      await eventSubscription.cancel();
      await outputSubscription.cancel();
    });

    await seat.close().timeout(const Duration(seconds: 1));

    expect(byteChannel.closeCalls, 1);
    expect(byteChannel.hasListeners, isFalse);
  });

  test(
    'explicit close is idempotent and interaction response is unsupported',
    () async {
      final byteChannel = HeadlessByteChannel();
      final seat = _seat(byteChannel);
      final signals = _watch(seat);

      expect(
        () => seat.respond(
          const SeatInteractionResponse(interactionId: 'i1', payload: {}),
        ),
        throwsA(isA<UnsupportedError>()),
      );
      await seat.close();
      await seat.close();

      expect(signals.map((signal) => signal.runtimeType).toList(), [
        SeatReadySignal,
        SeatClosedSignal,
      ]);
      expect(byteChannel.closeCalls, 1);
      expect(byteChannel.hasListeners, isFalse);
    },
  );
}

HeadlessSeatChannel _seat(HeadlessByteChannel byteChannel) =>
    HeadlessSeatChannel(
      byteChannel: byteChannel,
      decoder: const RawHeadlessOutputDecoder(),
    );

SeatSubmission _submission(String text) =>
    SeatSubmission(deliveryId: 'd1', text: text);

List<SeatSignal> _watch(HeadlessSeatChannel seat) {
  final signals = <SeatSignal>[];
  final done = Completer<void>();
  seat.signals.listen(signals.add, onDone: done.complete);
  addTearDown(() async {
    await seat.close();
    await done.future.timeout(const Duration(seconds: 1));
  });
  return signals;
}

Future<void> _waitFor(bool Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 1));
  while (!predicate() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(predicate(), isTrue);
}

final class _ResultDecoder implements HeadlessOutputDecoder {
  _ResultDecoder({this.resultText = 'final'});

  final String resultText;

  @override
  HeadlessOutput decode(String line) =>
      HeadlessOutput(line: line, resultText: resultText);

  @override
  HeadlessResult finalize({
    required String rawStdout,
    required String stderr,
    required int exitCode,
  }) => HeadlessResult(
    text: 'raw',
    rawStdout: rawStdout,
    stderr: stderr,
    exitCode: exitCode,
  );
}

final class _ThrowingDecoder implements HeadlessOutputDecoder {
  @override
  HeadlessOutput decode(String line) => throw StateError('decode');

  @override
  HeadlessResult finalize({
    required String rawStdout,
    required String stderr,
    required int exitCode,
  }) => throw StateError('finalize');
}

final class _ThrowingFinalizeDecoder implements HeadlessOutputDecoder {
  @override
  HeadlessOutput decode(String line) => HeadlessOutput(line: line);

  @override
  HeadlessResult finalize({
    required String rawStdout,
    required String stderr,
    required int exitCode,
  }) => throw StateError('finalize');
}
