import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/acp/acp_frame_logger.dart';

void main() {
  test('redacts GEMINI_API_KEY values in frames', () {
    final logger = AcpFrameLogger();
    logger.logOutgoing(
      jsonEncode({
        'method': 'session/prompt',
        'env': {'GEMINI_API_KEY': 'super-secret'},
      }),
    );
    final text = logger.snapshot().join('\n');
    expect(text, contains('[REDACTED]'));
    expect(text, isNot(contains('super-secret')));
  });

  test('redacts unknown future secret keys in nested JSON', () {
    final secrets = {
      'FUTURE_API_KEY': 'future-api-value',
      'serviceAccessToken': 'future-access-value',
      'ROTATING_REFRESH_TOKEN': 'future-refresh-value',
      'clientSecret': 'future-client-value',
      'DB_PASSWORD': 'future-password-value',
      'authContent': {'nested': 'future-auth-content-value'},
    };
    final logger = AcpFrameLogger();
    logger.logOutgoing(
      jsonEncode({
        'method': 'session/prompt',
        'env': secrets,
        'diagnostic': 'keep-this',
      }),
    );

    final text = logger.snapshot().single;
    expect(text, contains('keep-this'));
    expect(text, contains('session/prompt'));
    expect(text, isNot(contains('future-')));
    expect(text, contains('[REDACTED]'));
  });

  test('redacts unknown future secret keys in ENV assignments', () {
    const lines = [
      'FUTURE_API_KEY=future-env-api-value',
      'serviceAccessToken=future-env-access-value',
      'ROTATING_REFRESH_TOKEN=future-env-refresh-value',
      'CLIENT_SECRET=future-env-client-value',
      "DB_PASSWORD='future env password value'",
      'AUTH_CONTENT={"nested":"future-env-auth-value"}',
      'Authorization=Bearer future-env-bearer-value',
      'PATH=/usr/bin',
    ];
    final logger = AcpFrameLogger();
    logger.logStderr(lines.join('\n'));

    final text = logger.snapshot().single;
    expect(text, contains('PATH=/usr/bin'));
    expect(text, isNot(contains('future-env-')));
    expect(text, isNot(contains('future env password value')));
    expect(text, contains('[REDACTED]'));
  });

  test('redacts escaped JSON string values without losing frame structure', () {
    const secret = 'quote" backslash\\ newline\n must-not-leak';
    final logger = AcpFrameLogger();
    logger.logOutgoing(
      jsonEncode({
        'method': 'session/prompt',
        'env': {'API_KEY': secret},
      }),
    );

    final text = logger.snapshot().single;
    expect(text, contains('"method":"session/prompt"'));
    expect(text, contains('"API_KEY":"[REDACTED]"'));
    expect(text, isNot(contains('must-not-leak')));
  });

  test('preserves non-secret diagnostics and similarly named keys', () {
    const frame =
        '{"method":"session/prompt","sessionId":"safe-id",'
        '"model":"safe-model","maxTokens":123,"tokenCount":7,'
        '"authStatus":{"kind":"none"},"SSH_AUTH_SOCK":"/tmp/ssh.sock",'
        '"keyboard":"safe-layout","monkey":"safe-animal"}';
    final logger = AcpFrameLogger();
    logger.logOutgoing(frame);
    logger.logStderr('PATH=/usr/bin SSH_AUTH_SOCK=/tmp/ssh.sock');

    expect(logger.snapshot(), [
      frame,
      'PATH=/usr/bin SSH_AUTH_SOCK=/tmp/ssh.sock',
    ]);
  });

  test('ring buffer caps at 200 entries, oldest dropped', () {
    final logger = AcpFrameLogger();
    for (var i = 0; i < 250; i++) {
      logger.logIncoming('frame-$i');
    }
    final all = logger.snapshot();
    expect(all.length, 200);
    expect(all.first, 'frame-50');
    expect(all.last, 'frame-249');
  });

  test('ring buffers are independent per direction', () {
    final logger = AcpFrameLogger();
    logger.logOutgoing('out-1');
    logger.logIncoming('in-1');
    logger.logIncoming('in-2');
    logger.logStderr('err-1');
    expect(logger.snapshot(direction: AcpFrameDirection.outgoing), ['out-1']);
    expect(logger.snapshot(direction: AcpFrameDirection.incoming), [
      'in-1',
      'in-2',
    ]);
    expect(logger.snapshot(direction: AcpFrameDirection.stderr), ['err-1']);
  });

  test('snapshot without direction returns all buffered entries', () {
    final logger = AcpFrameLogger();
    logger.logOutgoing('out-1');
    logger.logIncoming('in-1');
    logger.logStderr('err-1');
    final all = logger.snapshot();
    expect(all.length, 3);
    expect(all.toSet(), {'out-1', 'in-1', 'err-1'});
  });

  test('redacts GEMINI_API_KEY in stderr env form too', () {
    final logger = AcpFrameLogger();
    logger.logStderr('GEMINI_API_KEY=super-secret-2');
    final text = logger.snapshot().join('\n');
    expect(text, isNot(contains('super-secret-2')));
    expect(text, contains('GEMINI_API_KEY=[REDACTED]'));
  });

  test('redacts CURSOR_API_KEY values in frames', () {
    final logger = AcpFrameLogger();
    logger.logOutgoing(
      jsonEncode({
        'method': 'session/prompt',
        'env': {'CURSOR_API_KEY': 'secret'},
      }),
    );
    final text = logger.snapshot().join('\n');
    expect(text, contains('[REDACTED]'));
    expect(text, isNot(contains('secret')));
  });

  test('redacts CURSOR_AUTH_TOKEN in stderr env form too', () {
    final logger = AcpFrameLogger();
    logger.logStderr('CURSOR_AUTH_TOKEN=secret');
    final text = logger.snapshot().join('\n');
    expect(text, isNot(contains('secret')));
    expect(text, contains('CURSOR_AUTH_TOKEN=[REDACTED]'));
  });

  test('redacts OPENCODE_AUTH_CONTENT values in frames', () {
    final logger = AcpFrameLogger();
    logger.logOutgoing(
      jsonEncode({
        'method': 'session/prompt',
        'env': {'OPENCODE_AUTH_CONTENT': 'super-secret'},
      }),
    );
    final text = logger.snapshot().join('\n');
    expect(text, contains('[REDACTED]'));
    expect(text, isNot(contains('super-secret')));
  });

  test('redacts OPENCODE_AUTH_CONTENT in stderr env form too', () {
    final logger = AcpFrameLogger();
    logger.logStderr('OPENCODE_AUTH_CONTENT=super-secret-2');
    final text = logger.snapshot().join('\n');
    expect(text, isNot(contains('super-secret-2')));
    expect(text, contains('OPENCODE_AUTH_CONTENT=[REDACTED]'));
  });

  test('redacts indented JSON OPENCODE_AUTH_CONTENT payloads', () {
    const secretKey = 'sk-live-must-not-appear';
    const blob =
        '''
{
  "openai": {
    "type": "api",
    "key": "$secretKey"
  }
}''';
    final logger = AcpFrameLogger();
    logger.logOutgoing(
      jsonEncode({
        'method': 'session/prompt',
        'env': {'OPENCODE_AUTH_CONTENT': blob},
      }),
    );
    logger.logStderr('OPENCODE_AUTH_CONTENT=$blob');
    final text = logger.snapshot().join('\n');
    expect(text, isNot(contains(secretKey)));
    expect(text, contains('[REDACTED]'));
    expect(text, contains('OPENCODE_AUTH_CONTENT=[REDACTED]'));
  });

  test('redacts truncated OPENCODE_AUTH_CONTENT stderr chunks', () {
    const secretKey = 'sk-trunc-must-not-appear';
    const truncated =
        '''
OPENCODE_AUTH_CONTENT={
  "openai": {
    "type": "api",
    "key": "$secretKey"
''';
    final logger = AcpFrameLogger();
    logger.logStderr(truncated);
    final text = logger.snapshot().join('\n');
    expect(text, isNot(contains(secretKey)));
    expect(text, contains('[REDACTED]'));
  });

  test('does not mirror to the app log by default', () {
    expect(AcpFrameLogger().mirrorToLog, isFalse);
  });

  test('can enable and disable log mirroring explicitly', () {
    expect(AcpFrameLogger(mirrorToLog: true).mirrorToLog, isTrue);
    final logger = AcpFrameLogger(mirrorToLog: false);
    logger.logOutgoing('{"ok":true}');
    expect(logger.snapshot(), isNotEmpty);
  });

  test('follows the process-wide switch unless overridden', () {
    addTearDown(() => AcpFrameLogger.mirrorEnabled = false);

    AcpFrameLogger.mirrorEnabled = true;
    expect(AcpFrameLogger().mirrorToLog, isTrue);
    expect(AcpFrameLogger(mirrorToLog: false).mirrorToLog, isFalse);

    AcpFrameLogger.mirrorEnabled = false;
    expect(AcpFrameLogger().mirrorToLog, isFalse);
    expect(AcpFrameLogger(mirrorToLog: true).mirrorToLog, isTrue);
  });
}
