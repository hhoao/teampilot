import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

@immutable
final class HeadlessProtocolConfig extends Equatable {
  const HeadlessProtocolConfig({this.timeout});

  final Duration? timeout;

  @override
  List<Object?> get props => [timeout];
}
