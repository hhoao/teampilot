import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

@immutable
final class HeadlessOutput extends Equatable {
  const HeadlessOutput({required this.line, this.resultText});

  final String line;
  final String? resultText;

  @override
  List<Object?> get props => [line, resultText];
}

@immutable
final class HeadlessResult extends Equatable {
  const HeadlessResult({
    required this.text,
    required this.rawStdout,
    required this.stderr,
    required this.exitCode,
  });

  final String text;
  final String rawStdout;
  final String stderr;
  final int exitCode;

  @override
  List<Object?> get props => [text, rawStdout, stderr, exitCode];
}
