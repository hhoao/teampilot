import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('installed takes the first line of --version stdout', () async {
    final probe = CliVersionProbe(
      runner: (exe, args, {environment, stdoutEncoding, stderrEncoding}) async {
        expect(exe, '/usr/bin/claude');
        expect(args, ['--version']);
        return ProcessResult(0, 0, '2.1.4 (Claude Code)\nextra\n', '');
      },
    );
    expect(await probe.installed('/usr/bin/claude'), '2.1.4');
  });

  test('installed extracts version from npm-style --version banners', () async {
    final probe = CliVersionProbe(
      runner: (exe, args, {environment, stdoutEncoding, stderrEncoding}) async {
        expect(exe, '/usr/bin/codex-acp');
        return ProcessResult(0, 0, 'agentclientprotocol/codex-acp 2.2.2\n', '');
      },
    );
    expect(await probe.installed('/usr/bin/codex-acp'), '2.2.2');
  });

  test('cliVersionToken strips banners and leading v', () {
    expect(cliVersionToken('2.1.4 (Claude Code)'), '2.1.4');
    expect(cliVersionToken('agentclientprotocol/codex-acp 2.2.2'), '2.2.2');
    expect(cliVersionToken('v0.44.1'), '0.44.1');
    expect(cliVersionToken('2.2.2'), '2.2.2');
    expect(cliVersionToken('not a version'), isNull);
  });

  test('installed returns null when --version fails', () async {
    final probe = CliVersionProbe(
      runner: (exe, args, {environment, stdoutEncoding, stderrEncoding}) async {
        return ProcessResult(0, 1, '', 'not found');
      },
    );
    expect(await probe.installed('/missing/claude'), isNull);
  });

  test('npmView reads npm view stdout', () async {
    final probe = CliVersionProbe(
      runner: (exe, args, {environment, stdoutEncoding, stderrEncoding}) async {
        expect(exe, 'npm');
        expect(args, ['view', '@anthropic-ai/claude-code', 'version']);
        return ProcessResult(0, 0, '2.2.0\n', '');
      },
    );
    expect(await probe.npmView('@anthropic-ai/claude-code'), '2.2.0');
  });

  test('npmView returns null on failure without throwing', () async {
    final probe = CliVersionProbe(
      runner: (exe, args, {environment, stdoutEncoding, stderrEncoding}) async {
        throw Exception('offline');
      },
    );
    expect(await probe.npmView('@anthropic-ai/claude-code'), isNull);
  });

  test('httpGetText returns the response body', () async {
    final probe = CliVersionProbe(
      httpText: (uri) async {
        expect(uri, Uri.parse('https://x.ai/cli/stable'));
        return '1.0.106\n';
      },
    );
    expect(
      await probe.httpGetText(Uri.parse('https://x.ai/cli/stable')),
      '1.0.106\n',
    );
  });

  test('httpGetText returns null on fetcher error', () async {
    final probe = CliVersionProbe(
      httpText: (uri) async => throw Exception('offline'),
    );
    expect(
      await probe.httpGetText(Uri.parse('https://x.ai/cli/stable')),
      isNull,
    );
  });

  test('httpGetText returns null on timeout', () async {
    final probe = CliVersionProbe(
      httpText: (uri) => Completer<String?>().future,
      httpTimeout: const Duration(milliseconds: 10),
    );
    expect(
      await probe.httpGetText(Uri.parse('https://x.ai/cli/stable')),
      isNull,
    );
  });

  group('defaultHttpTextFetcher', () {
    late HttpServer server;
    late Uri baseUri;
    String? lastUserAgent;
    var statusCode = 200;
    var body = '';

    setUp(() async {
      lastUserAgent = null;
      statusCode = 200;
      body = '';
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      baseUri = Uri.parse('http://127.0.0.1:${server.port}/stable');
      unawaited(
        server.forEach((request) async {
          lastUserAgent = request.headers.value(HttpHeaders.userAgentHeader);
          request.response.statusCode = statusCode;
          request.response.write(body);
          await request.response.close();
        }),
      );
    });

    tearDown(() => server.close(force: true));

    test('returns the UTF-8 body of a 2xx response', () async {
      body = '1.0.106 — 稳定版\n';

      expect(await defaultHttpTextFetcher(baseUri), body);
      expect(lastUserAgent, 'teampilot');
    });

    test('returns null for a non-2xx response', () async {
      statusCode = 404;
      body = 'nope';

      expect(await defaultHttpTextFetcher(baseUri), isNull);
    });

    test('returns null when the connection fails', () async {
      final closed = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = closed.port;
      await closed.close(force: true);

      expect(
        await defaultHttpTextFetcher(
          Uri.parse('http://127.0.0.1:$port/stable'),
        ),
        isNull,
      );
    });
  });
}
