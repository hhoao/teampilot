import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_antigravity/src/provider/acp_login_controller.dart';

void main() {
  test('extracts the browser URL from the adapter stderr line', () {
    final uri = parseAntigravityAuthUrl(
      'Open the following link to authenticate the ACP server: '
      'https://accounts.example.test/auth?state=abc',
    );
    expect(uri?.toString(), 'https://accounts.example.test/auth?state=abc');
    expect(parseAntigravityAuthUrl('starting'), isNull);
  });

  test('runs initialize then authenticate and emits the auth URL', () async {
    final channel = _FakeChannel();
    final controller = AntigravityAcpLoginController(channel: channel);
    final urls = <Uri>[];
    final sub = controller.authUrls.listen(urls.add);

    final done = controller.signIn();
    await pumpEventQueue();

    expect(channel.sent, hasLength(1));
    expect(channel.sent.single['method'], 'initialize');

    channel.stdout.add(jsonEncode({'jsonrpc': '2.0', 'id': 1, 'result': {}}));
    await pumpEventQueue();

    expect(channel.sent, hasLength(2));
    expect(channel.sent.last['method'], 'authenticate');
    expect(channel.sent.last['params'], {'methodId': 'oauth-personal'});

    channel.stderr.add(
      'Open the following link to authenticate the ACP server: '
      'https://accounts.example.test/auth?state=abc',
    );
    channel.stdout.add(jsonEncode({'jsonrpc': '2.0', 'id': 2, 'result': {}}));

    await done;
    expect(
      urls.single.toString(),
      'https://accounts.example.test/auth?state=abc',
    );
    await sub.cancel();
  });

  test('surfaces an authenticate error', () async {
    final channel = _FakeChannel();
    final controller = AntigravityAcpLoginController(channel: channel);

    final done = controller.signIn();
    await pumpEventQueue();
    channel.stdout.add(jsonEncode({'jsonrpc': '2.0', 'id': 1, 'result': {}}));
    await pumpEventQueue();
    channel.stdout.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': 2,
        'error': {'code': -32000, 'message': 'sign-in failed'},
      }),
    );

    await expectLater(
      done,
      throwsA(
        isA<AntigravityAcpLoginException>().having(
          (e) => e.message,
          'message',
          contains('sign-in failed'),
        ),
      ),
    );
  });

  test('fails when the adapter exits before responding', () async {
    final channel = _FakeChannel();
    final controller = AntigravityAcpLoginController(channel: channel);

    final done = controller.signIn();
    await pumpEventQueue();
    channel.exit.complete(1);

    await expectLater(done, throwsA(isA<AntigravityAcpLoginException>()));
  });
}

final class _FakeChannel implements AcpLoginChannel {
  final stdout = StreamController<String>.broadcast();
  final stderr = StreamController<String>.broadcast();
  final exit = Completer<int>();
  final sent = <Map<String, Object?>>[];
  var closed = false;

  @override
  Stream<String> get stdoutLines => stdout.stream;

  @override
  Stream<String> get stderrLines => stderr.stream;

  @override
  Future<int> get exitCode => exit.future;

  @override
  Future<void> send(Map<String, Object?> message) async {
    sent.add(message);
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}
