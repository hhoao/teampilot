import 'send_intent.dart';
import 'send_ports.dart';
import 'send_transaction.dart';

class AcpSendChannel implements SendChannel {
  AcpSendChannel(this._send);

  final bool Function(SendTransaction tx) _send;

  @override
  SendChannelKind get kind => SendChannelKind.acp;

  @override
  Future<SendChannelResult> deliver(SendTransaction tx) async {
    try {
      return SendChannelResult(accepted: _send(tx));
    } on Object catch (error) {
      return SendChannelResult(accepted: false, error: error);
    }
  }
}

class PtySendChannel implements SendChannel {
  PtySendChannel(this._submit);

  final Future<bool> Function(SendTransaction tx) _submit;

  @override
  SendChannelKind get kind => SendChannelKind.pty;

  @override
  Future<SendChannelResult> deliver(SendTransaction tx) async {
    try {
      return SendChannelResult(accepted: await _submit(tx));
    } on Object catch (error) {
      return SendChannelResult(accepted: false, error: error);
    }
  }
}

class MailboxSendChannel implements SendChannel {
  MailboxSendChannel(this._send);

  final Future<String?> Function(SendTransaction tx) _send;

  @override
  SendChannelKind get kind => SendChannelKind.mailbox;

  @override
  Future<SendChannelResult> deliver(SendTransaction tx) async {
    try {
      final mailId = await _send(tx);
      final accepted = mailId != null && mailId.isNotEmpty;
      return SendChannelResult(
        accepted: accepted,
        mailId: accepted ? mailId : null,
      );
    } on Object catch (error) {
      return SendChannelResult(accepted: false, error: error);
    }
  }
}
