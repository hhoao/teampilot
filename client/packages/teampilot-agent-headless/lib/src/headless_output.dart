import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

@immutable
final class HeadlessOutput extends Equatable {
  const HeadlessOutput({
    required this.line,
    this.resultText,
    this.events = const [],
  });

  final String line;
  final String? resultText;
  final List<SeatContentEvent> events;

  @override
  List<Object?> get props => [line, resultText, events];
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
