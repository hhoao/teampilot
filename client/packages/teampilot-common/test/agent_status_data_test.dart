import 'package:teampilot_common/teampilot_common.dart';
import 'package:test/test.dart';

void main() {
  test('AgentSeatAttention enumerates the three seat states', () {
    expect(AgentSeatAttention.values, [
      AgentSeatAttention.working,
      AgentSeatAttention.waiting,
      AgentSeatAttention.done,
    ]);
  });

  test('agentSeatKey is session+member scoped', () {
    expect(
      agentSeatKey(sessionId: 's1', memberId: 'm1'),
      isNot(agentSeatKey(sessionId: 's1', memberId: 'm2')),
    );
  });

  test('SeatLease equality is structural after inlining Equatable', () {
    final at = DateTime.utc(2026, 1, 2);
    final a = SeatLease(
      kind: SeatLeaseKind.backgroundTask,
      id: 't1',
      acquiredAt: at,
      label: 'bg',
    );
    final b = SeatLease(
      kind: SeatLeaseKind.backgroundTask,
      id: 't1',
      acquiredAt: at,
      label: 'bg',
    );
    final c = SeatLease(
      kind: SeatLeaseKind.inFlightTask,
      id: 't1',
      acquiredAt: at,
      label: 'bg',
    );
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a == c, isFalse);
    expect(
      seatLeaseTtl(SeatLeaseKind.inFlightTask),
      const Duration(minutes: 60),
    );
  });

  test('exit plan fingerprint is stable and distinguishes payloads', () {
    expect(
      exitPlanModeFingerprint(planText: 'p', planFilePath: null),
      exitPlanModeFingerprint(planText: 'p', planFilePath: null),
    );
    expect(
      exitPlanModeFingerprint(planText: 'p', planFilePath: null),
      isNot(exitPlanModeFingerprint(planText: 'q', planFilePath: null)),
    );
  });
}
