import 'dart:typed_data';

final class TuiInputCommand {
  const TuiInputCommand.bytes(this.bytes, {required this.canExecute});

  final Uint8List bytes;
  final bool Function() canExecute;
}

enum TuiInputCommandResult { written, dropped }

final class TuiInputCommandQueue {
  TuiInputCommandQueue({required void Function(Uint8List bytes) write})
    : _write = write;

  final void Function(Uint8List bytes) _write;
  Future<void> _tail = Future<void>.value();

  Future<TuiInputCommandResult> enqueue(TuiInputCommand command) {
    final next = _tail.then((_) {
      if (!command.canExecute()) return TuiInputCommandResult.dropped;
      _write(command.bytes);
      return TuiInputCommandResult.written;
    });
    _tail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }
}
