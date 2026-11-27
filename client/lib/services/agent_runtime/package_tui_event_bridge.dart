import 'package:teampilot_common/teampilot_common.dart';

import 'production_tui_session_runtime.dart';

final class PackageTuiEventBridge {
  PackageTuiEventBridge({
    required PackageTuiExecutionRuntime? Function(RuntimeSeatKey seat) resolve,
  }) : _resolve = resolve;

  final PackageTuiExecutionRuntime? Function(RuntimeSeatKey seat) _resolve;

  bool apply(RuntimeEventEnvelope event) {
    final runtime = _resolve(event.seat);
    if (runtime == null) return false;
    switch (event.kind) {
      case RuntimeEventKind.promptSubmitted:
        runtime.acknowledgePrompt(
          deliveryId: _deliveryId(event.raw),
          nativeEventId: event.nativeEventId,
          prompt: event.prompt,
        );
      case RuntimeEventKind.seatIdle:
        runtime.observeIdle();
      case RuntimeEventKind.statusReported:
        final raw = event.raw;
        if (raw != null) {
          runtime.observeContent(
            raw,
            nativeEventId: event.nativeEventId,
            occurredAt: event.occurredAt,
          );
        }
    }
    return true;
  }

  String? _deliveryId(Map<String, Object?>? raw) {
    final value = raw?['deliveryId'] ?? raw?['delivery_id'];
    return value is String && value.trim().isNotEmpty ? value.trim() : null;
  }
}
