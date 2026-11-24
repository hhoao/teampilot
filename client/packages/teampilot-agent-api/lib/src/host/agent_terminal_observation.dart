import 'dart:typed_data';

import 'package:teampilot_common/teampilot_common.dart';

/// Cursor-style OSC title event exposed to agent observation contributors.
final class AgentOscTitle {
  const AgentOscTitle(this.title);

  final String title;
}

/// Per-PTY context exposed to agent observation contributors.
abstract interface class AgentTerminalObservationSeat {
  String get sessionId;
  String get memberId;
  AgentAttentionPort? get attention;
  bool Function()? get skipPermissions;
}

abstract interface class AgentTerminalObservationSubscription {
  void cancel();
}

abstract interface class AgentTerminalInputTransform {
  int get order;
  Uint8List transform(Uint8List bytes, AgentTerminalObservationSeat seat);
}

abstract interface class AgentTerminalObservationBus {
  AgentTerminalObservationSubscription subscribeOscTitle(
    void Function(AgentOscTitle event) onEvent,
  );

  AgentTerminalObservationSubscription addInputTransform(
    AgentTerminalInputTransform transform,
  );
}

abstract interface class AgentTerminalObservationBinding {
  void unbind();
}

abstract interface class AgentTerminalObservationContributor {
  AgentTerminalObservationBinding bind(
    AgentTerminalObservationBus bus,
    AgentTerminalObservationSeat seat,
  );
}
