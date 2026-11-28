import 'package:flutter/widgets.dart';

/// Propagates whether the current [AiMessage] is still streaming so text
/// parts can throttle markdown compile without delaying the final frame.
class AiMessageStreamingScope extends InheritedWidget {
  const AiMessageStreamingScope({
    required this.streaming,
    this.liveTurn = false,
    required super.child,
    super.key,
  });

  final bool streaming;

  /// Whether this message is the live turn's tip (a turn is actively
  /// producing output). Unlike [streaming], which follows the message status,
  /// this is driven by the host's live chrome: structured (ACP) messages stay
  /// [AiMessageStatus.complete] while streaming, so status alone cannot tell a
  /// tool call that is still executing from one left incomplete.
  final bool liveTurn;

  static bool of(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<AiMessageStreamingScope>()
            ?.streaming ??
        false;
  }

  static bool liveTurnOf(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<AiMessageStreamingScope>()
            ?.liveTurn ??
        false;
  }

  @override
  bool updateShouldNotify(AiMessageStreamingScope oldWidget) =>
      streaming != oldWidget.streaming || liveTurn != oldWidget.liveTurn;
}
