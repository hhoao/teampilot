import 'package:equatable/equatable.dart';

/// Semantic class of a native tool call (`ToolCall.kind`).
///
/// The verbs are generic: ACP's wire values are the same words, and an agent
/// that reports no kind, or one this build does not know, leaves it null or
/// [other] instead of failing the event.
enum ToolCallKind {
  read,
  edit,
  delete,
  move,
  search,
  execute,
  think,
  fetch,
  switchMode,
  other;

  /// Parses a wire value, degrading an unknown kind to [other].
  ///
  /// An agent may report a kind this build does not know yet; dropping the
  /// whole event over an icon is worse than showing the generic card.
  static ToolCallKind? parse(Object? raw) {
    if (raw == null) return null;
    if (raw is! String) {
      throw const FormatException('Expected nullable tool kind string');
    }
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return other;
  }
}

/// A file the tool call touched (`ToolCall.locations`).
final class ToolLocationSnapshot with Equatable {
  const ToolLocationSnapshot({required this.path, this.line})
    : assert(path.length > 0);

  final String path;

  /// 1-based line number, when the agent reported one.
  final int? line;

  @override
  List<Object?> get props => [path, line];
}
