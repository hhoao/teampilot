import 'headless_output.dart';

abstract interface class HeadlessOutputDecoder {
  HeadlessOutput decode(String line);

  HeadlessResult finalize({
    required String rawStdout,
    required String stderr,
    required int exitCode,
  });
}

final class RawHeadlessOutputDecoder implements HeadlessOutputDecoder {
  const RawHeadlessOutputDecoder();

  @override
  HeadlessOutput decode(String line) => HeadlessOutput(line: line);

  @override
  HeadlessResult finalize({
    required String rawStdout,
    required String stderr,
    required int exitCode,
  }) => HeadlessResult(
    text: rawStdout.trim(),
    rawStdout: rawStdout,
    stderr: stderr,
    exitCode: exitCode,
  );
}
