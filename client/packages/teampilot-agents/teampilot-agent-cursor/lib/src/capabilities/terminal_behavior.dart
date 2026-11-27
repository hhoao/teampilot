import 'dart:typed_data';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// Classifies Cursor PTY OSC titles into permission attention.
///
/// Bare native title `"Cursor Agent"` is a no-op (null) — cursor-agent re-emits
/// it constantly and it carries no permission signal. Titles containing
/// `action required` / `permission` / `waiting` map to [AgentSeatAttention.waiting].
AgentSeatAttention? detectCursorTitleAttention(String title) {
  if (title.isEmpty) return null;
  final trimmed = title.trim();
  if (trimmed.toLowerCase() == 'cursor agent') return null;

  final lower = trimmed.toLowerCase();
  if (lower.contains('action required') ||
      lower.contains('permission') ||
      lower.contains('waiting')) {
    return AgentSeatAttention.waiting;
  }
  return null;
}

/// True when [title] is cursor-agent's bare native OSC title (case-insensitive).
bool isCursorNativeTitle(String title) =>
    title.trim().toLowerCase() == 'cursor agent';

final class CursorTerminalBehavior
    implements
        TerminalBehaviorCapability,
        PackageTuiExecutionCapability,
        AgentTerminalObservationContributor {
  const CursorTerminalBehavior();
  @override
  bool get supportsTurnInterrupt => true;
  @override
  TurnInterruptPlan get interruptPlan =>
      const TurnInterruptPlan(steps: ['\x03']);
  @override
  bool get usesFullScreenInput => true;
  @override
  Duration get fullScreenPasteSettleDelay => const Duration(milliseconds: 150);
  // Cursor echoes staged input, then keeps submitted text in transcript while
  // repainting a fresh composer below it; ACK on composer movement, not clear.
  @override
  bool get usesGridPasteAck => true;
  @override
  bool get usesHookSubmitAck => true;
  @override
  bool get usesPasteBaseline => true;
  @override
  int get pasteZoneBottomPad => 3;

  @override
  TerminalPathDropBehavior get pathDropBehavior =>
      TerminalPathDropBehavior.defaultFor(usesFullScreenInput: true);
  @override
  FullscreenCrAckStrategy get fullscreenCrAckStrategy =>
      FullscreenCrAckStrategy.composerMovesDown;
  @override
  bool get mentionAutocompletePopup => false;

  @override
  FullscreenInputReadiness get inputReadiness => const FullscreenInputReadiness(
    readyNeedles: ['→'],
    // Startup TUI full-screen redraws keep → visible while the probe is
    // still flashing. Wait until chrome AND probe contents stop changing
    // before paste+CR, same as Codex resume history replay.
    readyDwell: Duration(seconds: 1),
  );
  @override
  Duration get startupDeadline => const Duration(seconds: 45);

  @override
  AgentTerminalObservationBinding bind(
    AgentTerminalObservationBus bus,
    AgentTerminalObservationSeat seat,
  ) {
    var titleWaiting = false;
    final titleSub = bus.subscribeOscTitle((event) {
      final attention = seat.attention;
      final skipPermissions = seat.skipPermissions;
      if (attention == null || skipPermissions == null) return;

      final title = event.title;
      // Bare native title is a no-op so per-turn re-emissions cannot clear sticky
      // waiting (Orca rule). Clear only on a non-native title that is not waiting.
      if (isCursorNativeTitle(title)) return;

      final classified = detectCursorTitleAttention(title);
      if (classified == AgentSeatAttention.waiting) {
        final skip = skipPermissions();
        attention.applyEvent(
          sessionId: seat.sessionId,
          memberId: seat.memberId,
          event: const AgentStatusEvent(state: AgentSeatAttention.waiting),
          skipPermissions: skip,
        );
        if (!skip) titleWaiting = true;
        return;
      }

      if (titleWaiting) {
        attention.applyEvent(
          sessionId: seat.sessionId,
          memberId: seat.memberId,
          event: const AgentStatusEvent(state: AgentSeatAttention.done),
          skipPermissions: skipPermissions(),
        );
        titleWaiting = false;
      }
    });
    final transformSub = bus.addInputTransform(
      const _StripColorSchemeReportTransform(),
    );
    return _CallbackObservationBinding(() {
      titleSub.cancel();
      transformSub.cancel();
    });
  }
}

final class _StripColorSchemeReportTransform
    implements AgentTerminalInputTransform {
  const _StripColorSchemeReportTransform();

  @override
  int get order => 200;

  @override
  Uint8List transform(Uint8List bytes, AgentTerminalObservationSeat seat) =>
      stripColorSchemeReport(bytes);
}

final class _CallbackObservationBinding
    implements AgentTerminalObservationBinding {
  _CallbackObservationBinding(this._unbind);

  final void Function() _unbind;
  var _done = false;

  @override
  void unbind() {
    if (_done) return;
    _done = true;
    _unbind();
  }
}
