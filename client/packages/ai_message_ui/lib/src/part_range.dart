import 'package:flutter/foundation.dart';

/// Half-open part range `[start, end)` inside a single [AiMessage.parts],
/// optionally cut inside its boundary text parts.
///
/// One agent-authored text part can span tens of thousands of characters, so a
/// slice sometimes has to end (and the next one begin) mid-part. [startOffset]
/// skips characters at the start of `parts[start]`; [endOffset] keeps only up
/// to that character in `parts[end - 1]`, and `-1` keeps the whole part.
/// Offsets only ever apply to text parts: hosts cut at markdown block
/// boundaries so each slice stays valid markdown on its own.
@immutable
class AiPartRange {
  const AiPartRange({
    required this.start,
    required this.end,
    this.startOffset = 0,
    this.endOffset = -1,
  }) : assert(start >= 0),
       assert(end >= start),
       assert(startOffset >= 0),
       assert(endOffset >= -1);

  final int start;
  final int end;
  final int startOffset;
  final int endOffset;

  int get length => end - start;
  bool get isEmpty => end <= start;

  /// True when the slice begins at the message's first part.
  bool get startsAtMessageStart => start == 0 && startOffset == 0;

  @override
  bool operator ==(Object other) =>
      other is AiPartRange &&
      other.start == start &&
      other.end == end &&
      other.startOffset == startOffset &&
      other.endOffset == endOffset;

  @override
  int get hashCode => Object.hash(start, end, startOffset, endOffset);

  @override
  String toString() =>
      'AiPartRange($start, $end'
      '${startOffset == 0 ? '' : ', +$startOffset'}'
      '${endOffset < 0 ? '' : ', -$endOffset'})';
}
