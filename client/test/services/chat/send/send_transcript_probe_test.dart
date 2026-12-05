import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';
import 'package:teampilot/services/chat/send/send_transcript_probe.dart';

SendTransaction _tx() => SendTransaction(
  id: 'turn-1',
  intent: SendIntent(
    workspaceId: 'ws',
    sessionId: 's1',
    memberId: 'm',
    text: 'hello',
    origin: SendOrigin.landing,
  ),
  channel: SendChannelKind.acp,
  phase: SendPhase.delivering,
  createdAt: DateTime.utc(2026, 12, 2),
  updatedAt: DateTime.utc(2026, 12, 2),
);

void main() {
  test('returns true once the predicate matches', () async {
    var checks = 0;
    final probe = SendTranscriptProbe(
      hasLanded: (tx) async => ++checks >= 2,
      pollInterval: Duration.zero,
    );
    expect(await probe.awaitLanded(_tx(), cancelled: () => false), isTrue);
    expect(checks, 2);
  });

  test('returns false when cancelled before landing', () async {
    final probe = SendTranscriptProbe(
      hasLanded: (tx) async => false,
      pollInterval: Duration.zero,
    );
    expect(await probe.awaitLanded(_tx(), cancelled: () => true), isFalse);
  });

  test('a throwing predicate keeps polling instead of failing', () async {
    var checks = 0;
    final probe = SendTranscriptProbe(
      hasLanded: (tx) async {
        if (++checks < 2) throw StateError('read failed');
        return true;
      },
      pollInterval: Duration.zero,
    );
    expect(await probe.awaitLanded(_tx(), cancelled: () => false), isTrue);
    expect(checks, 2);
  });

  test('the one-shot probe reports not landed when the read throws', () async {
    final probe = SendTranscriptProbe(
      hasLanded: (tx) async => throw StateError('read failed'),
    );
    expect(await probe.hasLanded(_tx()), isFalse);
  });
}
