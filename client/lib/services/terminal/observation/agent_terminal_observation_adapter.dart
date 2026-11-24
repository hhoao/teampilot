import 'dart:typed_data';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../../cli/registry/capabilities/terminal_observation_contributor.dart';
import 'terminal_observation_bus.dart';
import 'terminal_observation_events.dart';
import 'terminal_observation_seat.dart';

final class AgentObservationSeatAdapter
    implements AgentTerminalObservationSeat {
  const AgentObservationSeatAdapter(this.seat);

  final TerminalObservationSeat seat;

  @override
  String get sessionId => seat.sessionId;
  @override
  String get memberId => seat.memberId;
  @override
  AgentAttentionPort? get attention => seat.attention;
  @override
  bool Function()? get skipPermissions => seat.skipPermissions;
}

final class AgentObservationSubscriptionAdapter
    implements AgentTerminalObservationSubscription {
  const AgentObservationSubscriptionAdapter(this.subscription);

  final TerminalObservationSubscription subscription;

  @override
  void cancel() => subscription.cancel();
}

final class AgentObservationBusAdapter implements AgentTerminalObservationBus {
  AgentObservationBusAdapter(this.bus);

  final TerminalObservationBus bus;

  @override
  AgentTerminalObservationSubscription subscribeOscTitle(
    void Function(AgentOscTitle event) onEvent,
  ) => AgentObservationSubscriptionAdapter(
    bus.subscribe<OscTitle>((event) => onEvent(AgentOscTitle(event.title))),
  );

  @override
  AgentTerminalObservationSubscription addInputTransform(
    AgentTerminalInputTransform transform,
  ) => AgentObservationSubscriptionAdapter(
    bus.addInputTransform(_AgentInputTransform(transform)),
  );
}

final class _AgentInputTransform implements TerminalInputTransform {
  const _AgentInputTransform(this._transform);

  final AgentTerminalInputTransform _transform;

  @override
  int get order => _transform.order;

  @override
  Uint8List transform(Uint8List bytes, TerminalObservationSeat seat) =>
      _transform.transform(bytes, AgentObservationSeatAdapter(seat));
}

final class AgentObservationBindingAdapter
    implements TerminalObservationBinding {
  AgentObservationBindingAdapter(this.binding);

  final AgentTerminalObservationBinding binding;
  var _done = false;

  @override
  void unbind() {
    if (_done) return;
    _done = true;
    binding.unbind();
  }
}
