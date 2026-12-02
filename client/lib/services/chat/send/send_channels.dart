import 'send_intent.dart';
import 'send_ports.dart';
import 'send_transaction.dart';

class AcpSendChannel implements SendChannel {
  AcpSendChannel(this._send);

  final bool Function(SendTransaction tx) _send;

  @override
  SendChannelKind get kind => SendChannelKind.acp;

  @override
  Future<SendChannelResult> deliver(SendTransaction tx) async =>
      SendChannelResult(accepted: _send(tx));
}

class PtySendChannel implements SendChannel {
  PtySendChannel(this._submit);

  final Future<bool> Function(SendTransaction tx) _submit;

  @override
  SendChannelKind get kind => SendChannelKind.pty;

  @override
  Future<SendChannelResult> deliver(SendTransaction tx) async =>
      SendChannelResult(accepted: await _submit(tx));
}

class MailboxSendChannel implements SendChannel {
  MailboxSendChannel(this._send);

  final Future<String?> Function(SendTransaction tx) _send;

  @override
  SendChannelKind get kind => SendChannelKind.mailbox;

  @override
  Future<SendChannelResult> deliver(SendTransaction tx) async {
    final mailId = await _send(tx);
    return SendChannelResult(
      accepted: mailId != null && mailId.isNotEmpty,
      mailId: mailId,
    );
  }
}
