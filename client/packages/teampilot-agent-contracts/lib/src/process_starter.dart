import 'dart:typed_data';

typedef ProcessIo = ({
  Stream<Uint8List> stdout,
  Stream<Uint8List> stderr,
  Future<int> exitCode,
  void Function(Uint8List data) write,
  Future<void> Function() closeInput,
  Future<void> Function() close,
});

abstract interface class ProcessStarter {
  Future<ProcessIo> start({
    required String executable,
    required List<String> arguments,
    required Map<String, String> environment,
    required String workingDirectory,
  });
}
