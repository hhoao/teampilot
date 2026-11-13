import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  const declared = HookCliSupport(
    supported: true,
    approximate: true,
    nativeEvent: 'tool.execute.before',
  );
  const supports = <HookEvent, HookCliSupport>{
    HookEvent.preToolUse: declared,
    HookEvent.stop: HookCliSupport(supported: true, nativeEvent: 'Stop'),
  };
  const cap = HookSupportCapability(supports);

  test('support() returns the declared HookCliSupport on a hit', () {
    final hit = cap.support(HookEvent.preToolUse);
    expect(hit.supported, isTrue);
    expect(hit.approximate, isTrue);
    expect(hit.nativeEvent, 'tool.execute.before');
  });

  test(
    'support() returns supported:false on a miss (absent = unsupported)',
    () {
      final miss = cap.support(HookEvent.sessionStart);
      expect(miss.supported, isFalse);
      expect(miss.approximate, isFalse);
      expect(miss.nativeEvent, isNull);
    },
  );

  test('the const support map is not mutated by hit/miss lookups', () {
    expect(cap.supports.length, 2);
    // Exercise a hit and a miss; neither may insert into the const map.
    expect(cap.support(HookEvent.preToolUse).supported, isTrue);
    expect(cap.support(HookEvent.notification).supported, isFalse);
    expect(cap.supports.length, 2);
    expect(cap.supports.containsKey(HookEvent.preToolUse), isTrue);
    expect(cap.supports.containsKey(HookEvent.notification), isFalse);
  });

  test('HookSupportCapability is an AgentCapability', () {
    expect(cap, isA<AgentCapability>());
  });
}
