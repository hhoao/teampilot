import 'dart:async';

import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';

final class ControlledTuiProtocolEvents {
  final _controller = StreamController<TuiProtocolEvent>.broadcast(sync: true);

  Stream<TuiProtocolEvent> get stream => _controller.stream;

  void emit(TuiProtocolEvent event) {
    if (!_controller.isClosed) _controller.add(event);
  }

  Future<void> close() => _controller.close();
}
