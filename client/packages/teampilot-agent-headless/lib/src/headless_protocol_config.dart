import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

@immutable
final class HeadlessProtocolConfig extends Equatable {
  const HeadlessProtocolConfig({this.timeout, this.promptViaStdin = true});

  final Duration? timeout;
  final bool promptViaStdin;

  @override
  List<Object?> get props => [timeout, promptViaStdin];
}
