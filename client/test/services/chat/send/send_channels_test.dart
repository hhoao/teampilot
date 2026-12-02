import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/send/send_channels.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';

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
  test('ACP reports accepted with no mail id', () async {
    String? seen;
    final channel = AcpSendChannel((tx) {
      seen = tx.id;
      return true;
    });
    final result = await channel.deliver(_tx());
    expect(result.accepted, isTrue);
    expect(result.mailId, isNull);
    expect(seen, 'turn-1');
  });

  test('ACP refusal is a rejected result, not a throw', () async {
    final channel = AcpSendChannel((_) => false);
    final result = await channel.deliver(_tx());
    expect(result.accepted, isFalse);
  });

  test('PTY submit false is a rejected result', () async {
    final channel = PtySendChannel((_) async => false);
    final result = await channel.deliver(_tx());
    expect(result.accepted, isFalse);
  });

  test('PTY submit true is an accepted result', () async {
    final channel = PtySendChannel((_) async => true);
    final result = await channel.deliver(_tx());
    expect(result.accepted, isTrue);
  });

  test('mailbox carries the mail id', () async {
    final channel = MailboxSendChannel((_) async => 'mail-9');
    final result = await channel.deliver(_tx());
    expect(result.accepted, isTrue);
    expect(result.mailId, 'mail-9');
  });

  test('mailbox empty id is a rejected result with no mail id', () async {
    final channel = MailboxSendChannel((_) async => '');
    final result = await channel.deliver(_tx());
    expect(result.accepted, isFalse);
    expect(result.mailId, isNull);
  });

  test('a throwing callback becomes a rejected result', () async {
    final channel = AcpSendChannel((_) => throw StateError('boom'));
    final result = await channel.deliver(_tx());
    expect(result.accepted, isFalse);
    expect(result.error, isA<StateError>());
  });
}
