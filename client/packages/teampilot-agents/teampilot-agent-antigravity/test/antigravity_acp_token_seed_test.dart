import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_antigravity/src/provider/acp_token_seed.dart';

import 'support/in_memory_filesystem.dart';

const _loginToken =
    '/tp/cli-login/antigravity/antigravity/home/.gemini/antigravity-acp/'
    'acp_token.json';
const _hostToken = '/home/u/.gemini/antigravity-acp/acp_token.json';
const _sessionHome = '/tp/sessions/s1/runtime/antigravity/home';
const _sessionToken = '$_sessionHome/.gemini/antigravity-acp/acp_token.json';

void main() {
  test('copies the host ACP token into the isolated session home', () async {
    final fs = InMemoryFilesystem();
    await fs.writeBytes(_hostToken, utf8.encode('{"refresh_token":"host"}'));

    final copied = await copyAntigravityAcpToken(
      sourceFs: fs,
      sources: const [_loginToken, _hostToken],
      workFs: fs,
      workPathContext: fs.pathContext,
      sessionHome: _sessionHome,
    );

    expect(copied, isTrue);
    expect(await fs.readString(_sessionToken), '{"refresh_token":"host"}');
  });

  test('prefers the persistent sign-in token over the host token', () async {
    final fs = InMemoryFilesystem();
    await fs.writeBytes(_loginToken, utf8.encode('{"refresh_token":"login"}'));
    await fs.writeBytes(_hostToken, utf8.encode('{"refresh_token":"host"}'));

    final copied = await copyAntigravityAcpToken(
      sourceFs: fs,
      sources: const [_loginToken, _hostToken],
      workFs: fs,
      workPathContext: fs.pathContext,
      sessionHome: _sessionHome,
    );

    expect(copied, isTrue);
    expect(await fs.readString(_sessionToken), '{"refresh_token":"login"}');
  });

  test('reports no copy when neither source has a token', () async {
    final fs = InMemoryFilesystem();

    final copied = await copyAntigravityAcpToken(
      sourceFs: fs,
      sources: const [_loginToken, _hostToken],
      workFs: fs,
      workPathContext: fs.pathContext,
      sessionHome: _sessionHome,
    );

    expect(copied, isFalse);
    expect(await fs.readBytes(_sessionToken), isNull);
  });
}
