import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'fullscreen_input_screen_probe.dart';

/// PTY + grid surface used by [FullscreenPtyAutomation] (production: terminal).
abstract interface class FullscreenPtyDeliveryPort {
  bool get isAborted;

  /// Visible viewport height in mirror-grid rows (0 when unknown).
  int get viewportRows;

  /// Mirror-grid cursor row of the terminal (TUI input position), `-1` unknown.
  /// Diagnostic aid for paste ACK misses (`[team-bus] pty-stage-miss`).
  int get cursorRow;

  /// Bottom row of the paste-ACK scan (composer, above [FullscreenCrAckConfig.pasteZoneBottomPad]).
  /// `-1` when unknown. Cursor leftover composer text sits here; transcript
  /// echoes are above it.
  int get pasteZoneComposerRow;

  FullscreenCrAckConfig get crAckConfig;

  Future<void> syncDisplayGrid();

  /// Completes on the next screen paint, or when [timeout] elapses.
  Future<void> waitForPaint({required Duration timeout});

  /// Paste-ACK location in the **bottom input zone**: bottom [scanRows] visible
  /// rows, no CLI composer prefix. Used by the paste ACK / baseline flow.
  FullscreenPromptAnchor? locatePasteZoneNeedle(
    String needle, {
    int scanRows = 24,
  });

  /// Collapsed-paste chrome (`[Pasted ~N lines]`) in the bottom input zone.
  FullscreenPromptAnchor? locateCollapsedPasteZoneNeedle({int scanRows = 24});

  bool isAtAnchor(FullscreenPromptAnchor anchor);

  bool isSubmittedAfterCr(FullscreenPromptAnchor anchor, {int scanRows = 24});

  /// Whether [needle] is still the body of the live input box (cursor input
  /// zone). Used by the CR retry guard: a needle still staged means a CR retry
  /// cannot duplicate the message.
  bool isNeedleStagedInCursorZone(String needle);

  Future<void> clearStagedInput({bool Function()? canExecute});

  Future<void> pasteText(String text, {bool Function()? canExecute});

  Future<void> submitCr({bool Function()? canExecute});

  /// Dismisses a composer popup that would consume the submit CR — e.g.
  /// Claude Code's file-mention autocomplete after pasting "@path" text.
  /// Writes ESC; harmless when no popup is open.
  Future<void> dismissComposerPopup();

  /// Bottom [scanRows] of the mirror grid for ACK-miss diagnostics.
  String describeProbeWindow({int scanRows = 24});
}
