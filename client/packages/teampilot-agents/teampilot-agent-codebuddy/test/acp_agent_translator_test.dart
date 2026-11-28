import 'package:acpd/acpd.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_codebuddy/teampilot_agent_codebuddy.dart';

void main() {
  test('codebuddy maps its private session_end to a stop reason', () {
    const translator = CodebuddyAcpTranslator();
    expect(translator.reportsOutOfTurnRunEnd, isTrue);
    expect(
      translator.translateOutOfTurnRunEnd({'sessionUpdate': 'session_end'}),
      StopReason.endTurn,
    );
    expect(
      translator.translateOutOfTurnRunEnd({
        'sessionUpdate': 'session_end',
        'stopReason': 'cancelled',
      }),
      StopReason.cancelled,
    );
    expect(
      translator.translateOutOfTurnRunEnd({
        'sessionUpdate': 'session_end',
        'stopReason': 'some_future_reason',
      }),
      StopReason.endTurn,
      reason: 'an unknown reason still means the run is over',
    );
    expect(
      translator.translateOutOfTurnRunEnd({
        'sessionUpdate': 'agent_message_chunk',
      }),
      isNull,
    );
  });
}
