import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'headless_output.dart';
import 'headless_output_decoder.dart';
import 'headless_protocol_config.dart';

final class HeadlessSeatChannel implements SeatChannel {
  HeadlessSeatChannel({
    required ByteChannel byteChannel,
    required HeadlessOutputDecoder decoder,
    HeadlessProtocolConfig config = const HeadlessProtocolConfig(),
  }) : _byteChannel = byteChannel,
       _decoder = decoder,
       _config = config {
    final timeout = config.timeout;
    if (timeout != null && timeout <= Duration.zero) {
      throw ArgumentError.value(
        timeout,
        'config.timeout',
        'must be greater than zero',
      );
    }
    _controller = StreamController<SeatSignal>.broadcast(
      onListen: _onListen,
      onCancel: _onCancel,
    );
    _eventsController = StreamController<SeatContentEvent>.broadcast(
      onListen: _onEventsListen,
      onCancel: _onEventsCancel,
    );
    _outputController = StreamController<HeadlessOutput>.broadcast();
    _lineDecoder = _HeadlessLineDecoder(raw: _rawStdout, onLine: _onStdoutLine);
    _stdoutSubscription = _byteChannel.input.listen(
      _lineDecoder.add,
      onError: _transportFailed,
      onDone: _stdoutDone,
    );
    _stderrSubscription = const Utf8Decoder(allowMalformed: true)
        .bind(_byteChannel.stderr)
        .listen(_stderr.write, onError: _transportFailed, onDone: _stderrDone);
    unawaited(
      _byteChannel.exitCode.then((code) {
        _exitCode = code;
        _exitSettled = true;
        _maybeFinalize();
      }, onError: _transportFailed),
    );
    _emit(const SeatReadySignal());
  }

  final ByteChannel _byteChannel;
  final HeadlessOutputDecoder _decoder;
  final HeadlessProtocolConfig _config;
  late final StreamController<SeatSignal> _controller;
  late final StreamController<SeatContentEvent> _eventsController;
  late final StreamController<HeadlessOutput> _outputController;
  late final _HeadlessLineDecoder _lineDecoder;
  late final StreamSubscription<Uint8List> _stdoutSubscription;
  late final StreamSubscription<String> _stderrSubscription;
  final _rawStdout = StringBuffer();
  final _stderr = StringBuffer();
  final _pendingSignals = <SeatSignal>[];
  final _pendingEvents = <SeatContentEvent>[];

  SeatSubmission? _active;
  String? _resultText;
  HeadlessResult? _result;
  int? _exitCode;
  Timer? _timeoutTimer;
  Future<void>? _closeFuture;
  bool _accepted = false;
  bool _stdinSettled = false;
  bool _stdoutSettled = false;
  bool _stderrSettled = false;
  bool _exitSettled = false;
  bool _ended = false;
  bool _hasListener = false;
  int _listenerCount = 0;
  bool _hasEventsListener = false;
  int _eventsListenerCount = 0;
  int _nextEventCursor = 0;

  @override
  Stream<SeatSignal> get signals => _controller.stream;

  @override
  Stream<SeatContentEvent> get events => _eventsController.stream;

  Stream<HeadlessOutput> get output => _outputController.stream;

  HeadlessResult? get result => _result;

  @override
  Future<SeatSubmissionResult> submit(SeatSubmission submission) async {
    if (_ended) {
      return const SeatSubmissionResult(
        status: SeatSubmissionStatus.failed,
        message: 'Headless seat is closed',
      );
    }
    if (submission.text.trim().isEmpty) {
      return const SeatSubmissionResult(
        status: SeatSubmissionStatus.failed,
        message: 'Headless prompt must not be empty',
      );
    }
    if (_active != null) {
      return const SeatSubmissionResult(
        status: SeatSubmissionStatus.failed,
        message: 'Headless seats accept exactly one prompt',
      );
    }

    _active = submission;
    _accepted = false;
    _startTimeout();
    try {
      if (_config.promptViaStdin) {
        _byteChannel.write(utf8.encode(submission.text));
      }
      await _byteChannel.closeInput();
    } on Object catch (error) {
      await _close(
        terminal: TurnFailedSignal(
          deliveryId: submission.deliveryId,
          message: 'Headless stdin delivery failed: $error',
        ),
      );
      return SeatSubmissionResult(
        status: SeatSubmissionStatus.failed,
        message: 'Headless stdin delivery failed: $error',
      );
    }
    if (_ended) {
      return SeatSubmissionResult(
        status: SeatSubmissionStatus.failed,
        message: 'Headless seat closed before stdin delivery completed',
      );
    }
    _stdinSettled = true;
    _maybeFinalize();
    return const SeatSubmissionResult(status: SeatSubmissionStatus.submitted);
  }

  @override
  Future<void> cancel(SeatCancelRequest request) async {
    if (_active?.deliveryId != request.deliveryId) return;
    await _close(terminal: TurnCancelledSignal(deliveryId: request.deliveryId));
  }

  @override
  Future<void> respond(SeatInteractionResponse response) {
    throw UnsupportedError(
      'Headless one-shot execution has no interaction protocol: '
      '${response.interactionId}',
    );
  }

  @override
  Future<void> close() => _close();

  void _startTimeout() {
    final timeout = _config.timeout;
    if (timeout == null) return;
    _timeoutTimer = Timer(timeout, () {
      final active = _active;
      if (active == null || _ended) return;
      unawaited(
        _close(
          terminal: TurnFailedSignal(
            deliveryId: active.deliveryId,
            message: 'Headless run timed out after ${timeout.inMilliseconds}ms',
          ),
        ),
      );
    });
  }

  void _onStdoutLine(String line) {
    if (_ended) return;
    try {
      final output = _decoder.decode(line);
      if (!_outputController.isClosed) _outputController.add(output);
      final resultText = output.resultText;
      if (resultText != null) _resultText = resultText;
      _ensureTurnStarted();
      for (final event in output.events) {
        _emitContent(event);
      }
    } on Object catch (error, stackTrace) {
      _fail('Headless stdout decoding failed: $error', stackTrace);
    }
  }

  void _ensureTurnStarted() {
    final active = _active;
    if (active == null || _accepted || _ended) return;
    _accepted = true;
    _emit(PromptAcknowledgedSignal(deliveryId: active.deliveryId));
    _emit(TurnStartedSignal(deliveryId: active.deliveryId));
  }

  void _stdoutDone() {
    if (_ended) return;
    try {
      _lineDecoder.finish();
    } on Object catch (error, stackTrace) {
      _fail('Headless stdout decoding failed: $error', stackTrace);
      return;
    }
    _stdoutSettled = true;
    _maybeFinalize();
  }

  void _stderrDone() {
    if (_ended) return;
    _stderrSettled = true;
    _maybeFinalize();
  }

  void _maybeFinalize() {
    if (_ended ||
        !_stdinSettled ||
        !_stdoutSettled ||
        !_stderrSettled ||
        !_exitSettled) {
      return;
    }
    unawaited(_finalize());
  }

  Future<void> _finalize() async {
    final active = _active;
    final exitCode = _exitCode!;
    if (active == null) {
      await _close();
      return;
    }
    if (exitCode != 0) {
      final stderr = _stderr.toString().trim();
      final stdout = _rawStdout.toString().trim();
      final detail = stderr.isNotEmpty
          ? stderr
          : stdout.isNotEmpty
          ? stdout
          : 'Headless process exited with code $exitCode';
      await _close(
        terminal: TurnFailedSignal(
          deliveryId: active.deliveryId,
          message: detail,
        ),
      );
      return;
    }

    try {
      final finalized = _decoder.finalize(
        rawStdout: _rawStdout.toString(),
        stderr: _stderr.toString(),
        exitCode: exitCode,
      );
      final resultText = _resultText;
      _result = resultText != null
          ? HeadlessResult(
              text: resultText,
              rawStdout: finalized.rawStdout,
              stderr: finalized.stderr,
              exitCode: finalized.exitCode,
            )
          : finalized;
      _ensureTurnStarted();
      await _close(
        terminal: TurnCompletedSignal(deliveryId: active.deliveryId),
      );
    } on Object catch (error) {
      await _close(
        terminal: TurnFailedSignal(
          deliveryId: active.deliveryId,
          message: 'Headless result decoding failed: $error',
        ),
      );
    }
  }

  void _transportFailed(Object error, StackTrace stackTrace) {
    if (_ended) return;
    unawaited(
      _close(
        terminal: _active == null
            ? null
            : TurnFailedSignal(
                deliveryId: _active!.deliveryId,
                message: 'Headless transport failed: $error',
              ),
      ),
    );
  }

  void _fail(String message, StackTrace stackTrace) {
    if (_ended) return;
    unawaited(
      _close(
        terminal: _active == null
            ? null
            : TurnFailedSignal(
                deliveryId: _active!.deliveryId,
                message: message,
              ),
      ),
    );
  }

  Future<void> _close({SeatSignal? terminal}) {
    final existing = _closeFuture;
    if (existing != null) return existing;
    final future = _runClose(terminal);
    _closeFuture = future;
    return future;
  }

  Future<void> _runClose(SeatSignal? terminal) async {
    if (_ended) return;
    _ended = true;
    _timeoutTimer?.cancel();
    _timeoutTimer = null;
    if (terminal != null) _emit(terminal);
    _emit(const SeatClosedSignal());
    try {
      await _byteChannel.close();
    } on Object {
      // The terminal signal already describes the run outcome.
    }
    await _stdoutSubscription.cancel();
    await _stderrSubscription.cancel();
    unawaited(_controller.close());
    unawaited(_eventsController.close());
    unawaited(_outputController.close());
  }

  void _emitContent(SeatContentEvent event) {
    if (_eventsController.isClosed) return;
    final content = event.sourceCursor == null
        ? SeatContentEvent(
            payload: event.payload,
            sourceCursor: EventCursor(
              source: EventSource.headless,
              value: '${++_nextEventCursor}',
            ),
            nativeEventId: event.nativeEventId,
            occurredAt: event.occurredAt,
          )
        : event;
    if (_hasEventsListener) {
      _eventsController.add(content);
    } else {
      _pendingEvents.add(content);
    }
  }

  void _emit(SeatSignal signal) {
    if (_controller.isClosed) return;
    if (_hasListener) {
      _controller.add(signal);
    } else {
      _pendingSignals.add(signal);
    }
  }

  void _onListen() {
    _listenerCount++;
    _hasListener = true;
    final pending = List<SeatSignal>.of(_pendingSignals);
    _pendingSignals.clear();
    for (final signal in pending) {
      if (!_controller.isClosed) _controller.add(signal);
    }
  }

  void _onCancel() {
    _listenerCount--;
    if (_listenerCount == 0) _hasListener = false;
  }

  void _onEventsListen() {
    _eventsListenerCount++;
    _hasEventsListener = true;
    final pending = List<SeatContentEvent>.of(_pendingEvents);
    _pendingEvents.clear();
    for (final event in pending) {
      if (!_eventsController.isClosed) _eventsController.add(event);
    }
  }

  void _onEventsCancel() {
    _eventsListenerCount--;
    if (_eventsListenerCount == 0) _hasEventsListener = false;
  }
}

final class _HeadlessLineDecoder {
  _HeadlessLineDecoder({required this.raw, required this.onLine})
    : _conversion = Utf8Decoder(
        allowMalformed: true,
      ).startChunkedConversion(_HeadlessTextSink(raw, onLine));

  final StringBuffer raw;
  final void Function(String line) onLine;
  final ByteConversionSink _conversion;

  void add(Uint8List bytes) => _conversion.add(bytes);

  void finish() => _conversion.close();
}

final class _HeadlessTextSink implements Sink<String> {
  _HeadlessTextSink(this.raw, this.onLine);

  final StringBuffer raw;
  final void Function(String line) onLine;
  final _buffer = StringBuffer();
  bool _pendingCr = false;

  @override
  void add(String data) {
    if (data.isEmpty) return;
    raw.write(data);
    var start = 0;
    var index = 0;
    if (_pendingCr) {
      _pendingCr = false;
      _emitLine();
      if (data.startsWith('\n')) {
        start = 1;
        index = 1;
      }
    }
    while (index < data.length) {
      final code = data.codeUnitAt(index);
      if (code != 13 && code != 10) {
        index++;
        continue;
      }
      _buffer.write(data.substring(start, index));
      if (code == 13 && index + 1 == data.length) {
        _pendingCr = true;
        return;
      }
      _emitLine();
      if (code == 13 && data.codeUnitAt(index + 1) == 10) {
        index += 2;
      } else {
        index++;
      }
      start = index;
    }
    _buffer.write(data.substring(start));
  }

  void _emitLine() {
    onLine(_buffer.toString());
    _buffer.clear();
  }

  @override
  void close() {
    if (_pendingCr || _buffer.isNotEmpty) {
      _pendingCr = false;
      _emitLine();
    }
  }
}
