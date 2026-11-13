import 'package:flutter/foundation.dart';

/// Half-open part range `[start, end)` inside a single [AiMessage.parts].
@immutable
class AiPartRange {
  const AiPartRange({required this.start, required this.end})
      : assert(start >= 0),
        assert(end >= start);

  final int start;
  final int end;

  int get length => end - start;
  bool get isEmpty => end <= start;

  @override
  bool operator ==(Object other) =>
      other is AiPartRange && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'AiPartRange($start, $end)';
}
