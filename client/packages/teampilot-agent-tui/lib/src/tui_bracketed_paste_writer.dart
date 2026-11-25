import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'tui_input_command_queue.dart';
import 'tui_protocol_config.dart';

final class TuiBracketedPasteWriter {
  TuiBracketedPasteWriter(
    ByteChannel channel, {
    void Function(Uint8List bytes)? onWrite,
  }) : _commands = TuiInputCommandQueue(
         write: (bytes) {
           onWrite?.call(bytes);
           channel.write(bytes);
         },
       );

  final TuiInputCommandQueue _commands;
  Future<void> _tail = Future<void>.value();

  static const ptyWriteChunkChars = 1024;

  Future<TuiInputCommandResult> pasteText(
    String text, {
    bool Function()? canExecute,
  }) => _serialize(
    () => _writeChunked('\x1b[200~$text\x1b[201~', canExecute: canExecute),
  );

  Future<void> clearStagedInput({
    int killLines = 3,
    bool Function()? canExecute,
  }) => _serialize(() async {
    final fence = canExecute ?? _always;
    for (var i = 0; i < killLines; i++) {
      final result = await _enqueue('\x15', canExecute: fence);
      if (result == TuiInputCommandResult.dropped) return;
      if (i < killLines - 1) {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
    }
  });

  Future<TuiInputCommandResult> submitCr({bool Function()? canExecute}) =>
      _serialize(() => _enqueue('\r', canExecute: canExecute ?? _always));

  Future<TuiInputCommandResult> dismissComposerPopup({
    bool Function()? canExecute,
  }) => _serialize(() => _enqueue('\x1b', canExecute: canExecute ?? _always));

  Future<void> writeInterrupt(
    TuiInterruptPlan plan, {
    bool Function()? canExecute,
  }) => _serialize(() async {
    final fence = canExecute ?? _always;
    for (var i = 0; i < plan.steps.length; i++) {
      final result = await _enqueue(plan.steps[i], canExecute: fence);
      if (result == TuiInputCommandResult.dropped) return;
      if (i < plan.steps.length - 1 && plan.gapBetweenSteps > Duration.zero) {
        await Future<void>.delayed(plan.gapBetweenSteps);
      }
    }
  });

  Future<TuiInputCommandResult> _writeChunked(
    String text, {
    bool Function()? canExecute,
  }) async {
    final fence = canExecute ?? _always;
    final runes = text.runes.toList(growable: false);
    if (runes.length <= ptyWriteChunkChars) {
      return _enqueue(text, canExecute: fence);
    }
    for (var i = 0; i < runes.length; i += ptyWriteChunkChars) {
      final end = math.min(i + ptyWriteChunkChars, runes.length);
      final result = await _enqueue(
        String.fromCharCodes(runes.sublist(i, end)),
        canExecute: fence,
      );
      if (result == TuiInputCommandResult.dropped) return result;
    }
    return TuiInputCommandResult.written;
  }

  Future<TuiInputCommandResult> _enqueue(
    String text, {
    required bool Function() canExecute,
  }) => _commands.enqueue(
    TuiInputCommand.bytes(utf8.encode(text), canExecute: canExecute),
  );

  Future<T> _serialize<T>(Future<T> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }
}

bool _always() => true;
