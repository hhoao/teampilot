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

  group('routeSessionUpdate', () {
    const translator = CodebuddyAcpTranslator();
    const ref = {'version': 1, 'sessionId': 'agent-child-1'};

    test('drops child content frames', () {
      final route = translator.routeSessionUpdate({
        'sessionUpdate': 'agent_message_chunk',
        'content': {'type': 'text', 'text': 'child text'},
        '_meta': {'codebuddy.ai/subagent': ref},
      });
      expect(route.drop, isTrue);
      expect(route.privateFrame, isNull);
    });

    test('drops child session_info_update frames that are not lifecycle', () {
      final route = translator.routeSessionUpdate({
        'sessionUpdate': 'session_info_update',
        '_meta': {'codebuddy.ai/subagent': ref},
      });
      expect(route.drop, isTrue);
      expect(route.privateFrame, isNull);
    });

    test('drops child frames tagged with the spawning tool call id', () {
      for (final kind in [
        'agent_message_chunk',
        'agent_thought_chunk',
        'tool_call',
        'tool_call_update',
      ]) {
        final route = translator.routeSessionUpdate({
          'sessionUpdate': kind,
          '_meta': {'codebuddy.ai/parentToolCallId': 'call_1'},
        });
        expect(route.drop, isTrue, reason: kind);
        expect(route.privateFrame, isNull, reason: kind);
      }
    });

    test('passes parent frames whose meta has only correlation ids', () {
      final route = translator.routeSessionUpdate({
        'sessionUpdate': 'agent_message_chunk',
        'content': {'type': 'text', 'text': 'parent text'},
        '_meta': {'codebuddy.ai/messageId': 'message-1'},
      });
      expect(route.drop, isFalse);
      expect(route.privateFrame, isNull);
    });

    test('still rewrites a lifecycle snapshot carrying the tool call id', () {
      final route = translator.routeSessionUpdate({
        'sessionUpdate': 'session_info_update',
        '_meta': {
          'codebuddy.ai/parentToolCallId': 'call_1',
          'codebuddy.ai/subagent': {
            'version': 1,
            'sessionId': 'agent-child-1',
            'parentToolCallId': 'call_1',
            'status': 'running',
          },
        },
      });
      expect(route.drop, isFalse);
      expect(route.privateFrame?['sessionUpdate'], 'subagent_spawned');
      expect(route.privateFrame?['subagentSessionId'], 'agent-child-1');
    });

    test('passes the parent Agent tool call through', () {
      final route = translator.routeSessionUpdate({
        'sessionUpdate': 'tool_call',
        'toolCallId': 'call_1',
        '_meta': {
          'codebuddy.ai/isSubagent': true,
          'codebuddy.ai/memberName': null,
        },
      });
      expect(route.drop, isFalse);
      expect(route.privateFrame, isNull);
    });

    test('rewrites a running lifecycle snapshot to subagent_spawned', () {
      final route = translator.routeSessionUpdate({
        'sessionUpdate': 'session_info_update',
        '_meta': {
          'codebuddy.ai/subagent': {
            'version': 1,
            'sessionId': 'agent-child-1',
            'parentToolCallId': 'call_1',
            'status': 'running',
            'role': 'general-purpose',
            'description': 'Implement Task 1',
          },
        },
      });
      expect(route.drop, isFalse);
      expect(route.privateFrame, {
        'sessionUpdate': 'subagent_spawned',
        'subagentSessionId': 'agent-child-1',
        'parentToolCallId': 'call_1',
        'name': 'general-purpose',
        'task': 'Implement Task 1',
      });
    });

    test('rewrites a finished lifecycle snapshot to subagent_state_update', () {
      final route = translator.routeSessionUpdate({
        'sessionUpdate': 'session_info_update',
        '_meta': {
          'codebuddy.ai/subagent': {
            'version': 1,
            'sessionId': 'agent-child-1',
            'parentToolCallId': 'call_1',
            'status': 'completed',
            'agentNickname': 'reviewer',
            'description': 'Review Task 1',
          },
        },
      });
      expect(route.drop, isFalse);
      expect(route.privateFrame, {
        'sessionUpdate': 'subagent_state_update',
        'subagentSessionId': 'agent-child-1',
        'parentToolCallId': 'call_1',
        'name': 'reviewer',
        'task': 'Review Task 1',
        'state': 'completed',
      });
    });
  });
}
