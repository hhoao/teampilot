import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/l10n_extensions.dart';
import '../../models/session_live_status.dart';
import '../../widgets/session_working_spinner.dart';
import 'session_history_live_chrome.dart';

/// Key on the single tail live-status row (kept for existing finders).
const Key kSessionHistoryRunningFooterKey = ValueKey(
  'session-history-live-status',
);

/// `mm:ss` below an hour, `h:mm:ss` at or above one hour.
String formatElapsedLabel(Duration elapsed) {
  final total = elapsed.isNegative ? 0 : elapsed.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
}

/// Resolve every live-status source into exactly one status.
///
/// Precedence (most specific first) is the whole point: callers pass raw state,
/// and the transcript renders whatever this returns — one row, never an
/// overlap of "running" plus "starting task".
SessionLiveStatus resolveSessionLiveStatus({
  required SessionHistoryLiveChrome liveChrome,
  required String? provisioningLabel,
  required String? backgroundLabel,
  required bool pendingEdit,
}) {
  final provisioning = provisioningLabel?.trim() ?? '';
  if (provisioning.isNotEmpty) {
    return SessionProvisioningStatus(provisioning);
  }
  if (pendingEdit) {
    return const SessionRunningStatus();
  }
  final background = backgroundLabel?.trim() ?? '';
  return switch (liveChrome) {
    SessionHistoryLiveChrome.background => SessionBackgroundStatus(
      background.isEmpty ? null : background,
    ),
    SessionHistoryLiveChrome.starting => const SessionStartingStatus(),
    SessionHistoryLiveChrome.running => const SessionRunningStatus(),
    SessionHistoryLiveChrome.none => const NoSessionLiveStatus(),
  };
}

/// Renders the single tail live status.
///
/// Owns the turn clock: the row only exists while a status is live (the
/// transcript drops the block for [NoSessionLiveStatus]), so mount time is the
/// turn start. The clock resets only when a new turn begins after out-of-turn
/// background work; connect, delivery retries, and remote provisioning all
/// belong to the same turn and keep it.
class SessionLiveStatusRow extends StatefulWidget {
  const SessionLiveStatusRow({
    required this.status,
    this.clock,
    this.startedAt,
    super.key,
  });

  final SessionLiveStatus status;

  /// Test seam for the turn clock; production reads the wall clock.
  @visibleForTesting
  final DateTime Function()? clock;

  /// Authoritative turn start when the caller has one (a send transaction);
  /// null falls back to mount time plus the background→turn reset rule.
  final DateTime? startedAt;

  @override
  State<SessionLiveStatusRow> createState() => _SessionLiveStatusRowState();
}

class _SessionLiveStatusRowState extends State<SessionLiveStatusRow> {
  static const Duration _tick = Duration(seconds: 1);

  late DateTime _startedAt;
  Timer? _timer;

  DateTime get _now => widget.clock?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _startedAt = widget.startedAt ?? _now;
    _syncTimer();
  }

  @override
  void didUpdateWidget(SessionLiveStatusRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final startedAt = widget.startedAt;
    if (startedAt != null) {
      if (startedAt != oldWidget.startedAt) _startedAt = startedAt;
    } else if (oldWidget.status is SessionBackgroundStatus &&
        (widget.status is SessionStartingStatus ||
            widget.status is SessionRunningStatus)) {
      _startedAt = _now;
    }
    _syncTimer();
  }

  void _syncTimer() {
    if (widget.status is! SessionRunningStatus) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(_tick, (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final Widget? content = switch (widget.status) {
      NoSessionLiveStatus() => null,
      SessionProvisioningStatus(:final label) => _row(
        context,
        marker: _spinner(scheme),
        label: label,
      ),
      SessionBackgroundStatus(:final label) => _row(
        context,
        marker: SessionBackgroundWorkMarker(
          size: 14,
          color: scheme.onSurfaceVariant,
        ),
        label: label == null
            ? l10n.session.historyBackgroundRunning
            : '${l10n.session.historyBackgroundRunning} · $label',
      ),
      SessionStartingStatus() => _row(
        context,
        marker: _spinner(scheme),
        label: l10n.session.historyStarting,
      ),
      SessionRunningStatus() => _row(
        context,
        marker: _spinner(scheme),
        label: l10n.session.historyRunningFor(
          duration: formatElapsedLabel(_now.difference(_startedAt)),
        ),
        semanticsLabel: l10n.session.historyRunningLabel,
        shimmer: true,
      ),
    };
    return content ?? const SizedBox.shrink();
  }

  Widget _spinner(ColorScheme scheme) =>
      SessionWorkingSpinner(size: 14, color: scheme.onSurfaceVariant);

  Widget _row(
    BuildContext context, {
    required Widget marker,
    required String label,
    String? semanticsLabel,
    bool shimmer = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final style = TpTextStyles.of(context).smColored(scheme.onSurfaceVariant);
    final Widget text = shimmer
        ? _ShimmerLabel(
            text: label,
            style: style,
            base: scheme.onSurfaceVariant,
            highlight: scheme.onSurface,
          )
        : Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          );
    final row = Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        key: kSessionHistoryRunningFooterKey,
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            marker,
            const SizedBox(width: 10),
            Flexible(child: text),
          ],
        ),
      ),
    );
    if (semanticsLabel == null) return row;
    // The visible text ticks every second; assistive tech gets a static label.
    return Semantics(
      container: true,
      liveRegion: true,
      label: semanticsLabel,
      child: ExcludeSemantics(child: row),
    );
  }
}

/// Sweeps a soft highlight across [text] without rebuilding the spinner.
class _ShimmerLabel extends StatefulWidget {
  const _ShimmerLabel({
    required this.text,
    required this.style,
    required this.base,
    required this.highlight,
  });

  final String text;
  final TextStyle style;
  final Color base;
  final Color highlight;

  @override
  State<_ShimmerLabel> createState() => _ShimmerLabelState();
}

class _ShimmerLabelState extends State<_ShimmerLabel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final label = Text(
      widget.text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: widget.style,
    );
    if (MediaQuery.disableAnimationsOf(context)) return label;
    return AnimatedBuilder(
      animation: _controller,
      child: label,
      builder: (context, child) {
        // Slide the highlight band from just left of the text to just right.
        final shift = -3.0 + _controller.value * 6.0;
        return ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (bounds) => LinearGradient(
            begin: Alignment(shift - 1, 0),
            end: Alignment(shift + 1, 0),
            colors: [widget.base, widget.highlight, widget.base],
            stops: const [0.0, 0.5, 1.0],
          ).createShader(bounds),
          child: child,
        );
      },
    );
  }
}
