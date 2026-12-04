import 'package:ai_message_core/ai_message_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../message_streaming_scope.dart';
import '../theme.dart';

/// Whether [part]'s tool-chrome affordances (spinner, in-progress label,
/// accent color) should read as running.
///
/// A call still marked [AiToolCallStatus.incomplete] counts as running while
/// its message is the live turn's tip: structured CLIs surface an executing
/// call as pending/incomplete until its result lands, so keying off the raw
/// status alone would show the settled "used" row while the tool still runs.
bool aiToolCallIsRunning(BuildContext context, AiToolCallPart part) {
  if (part.isRunning) return true;
  return part.status == AiToolCallStatus.incomplete &&
      AiMessageStreamingScope.liveTurnOf(context);
}

/// Thin, small ring with two symmetric gaps.
Widget _thinSpinner(Color color) => Center(
  child: TpIndeterminateSpinner(
    size: 14,
    strokeWidth: 1.5,
    symmetricGap: tpHollowLoaderGap,
    color: color,
  ),
);

class AiToolStatusIcon extends StatelessWidget {
  const AiToolStatusIcon({required this.part, this.color, super.key});

  final AiToolCallPart part;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fallback =
        color ?? AiMessageTheme.of(context).resolveToolTrigger(scheme);
    final running = aiToolCallIsRunning(context, part);
    final statusColor = switch (part) {
      AiToolCallPart(isError: true) => scheme.error,
      AiToolCallPart(isCancelled: true) => scheme.error,
      _ when running => scheme.primary,
      AiToolCallPart(status: AiToolCallStatus.complete) => AiMessageTheme.of(
        context,
      ).resolveToolSuccess(scheme),
      _ => fallback,
    };
    final Widget icon;
    if (running) {
      icon = _thinSpinner(statusColor);
    } else {
      icon = switch (part.status) {
        AiToolCallStatus.complete => Icon(
          Icons.check_circle_outline,
          size: 16,
          color: statusColor,
        ),
        AiToolCallStatus.incomplete => Icon(
          Icons.highlight_off,
          size: 16,
          color: statusColor,
        ),
        AiToolCallStatus.cancelled => Icon(
          Icons.cancel_outlined,
          size: 16,
          color: statusColor,
        ),
        // Unreachable: a still-running call is handled by [running] above.
        AiToolCallStatus.running => _thinSpinner(statusColor),
      };
    }
    return SizedBox(
      width: 16,
      height: 16,
      child: part.isError
          ? Icon(Icons.error_outline, size: 16, color: statusColor)
          : icon,
    );
  }
}
