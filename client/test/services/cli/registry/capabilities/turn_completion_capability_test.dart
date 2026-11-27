import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  final registry = AgentCatalog.instance;

  test('cursor declares stop done + PTY fallback + doorbell push', () {
    final cap = registry.capability<TeamBehaviorCapability>(
      const AgentId('cursor'),
    );
    expect(cap, isNotNull);
    expect(cap!.doneEventNames, {'stop'});
    expect(cap.requiresPtyFallback, isTrue);
    expect(cap.usesDoorbellPush, isTrue);
  });

  test('claude declares Stop/StopFailure done, no fallback, no push', () {
    final cap = registry.capability<TeamBehaviorCapability>(
      const AgentId('claude'),
    );
    expect(cap, isNotNull);
    expect(cap!.doneEventNames, {'Stop', 'StopFailure'});
    expect(cap.requiresPtyFallback, isFalse);
    expect(cap.usesDoorbellPush, isFalse);
  });

  test('opencode declares session.idle done, no fallback', () {
    final cap = registry.capability<TeamBehaviorCapability>(
      const AgentId('opencode'),
    );
    expect(cap, isNotNull);
    expect(cap!.doneEventNames, {'session.idle'});
    expect(cap.requiresPtyFallback, isFalse);
  });

  test('codex and flashskyai declare Stop/StopFailure done, no fallback', () {
    for (final cli in [const AgentId('codex'), const AgentId('flashskyai')]) {
      final cap = registry.capability<TeamBehaviorCapability>(cli);
      expect(cap, isNotNull);
      expect(cap!.doneEventNames, {'Stop', 'StopFailure'});
      expect(cap.requiresPtyFallback, isFalse);
      expect(cap.usesDoorbellPush, isFalse);
    }
  });
}
