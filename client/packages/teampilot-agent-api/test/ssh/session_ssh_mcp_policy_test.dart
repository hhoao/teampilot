import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('claudeAllowEntries lists ssh tools', () {
    expect(
      SessionSshMcpPolicy.claudeAllowEntries,
      containsAll([
        'mcp__ssh__list-servers',
        'mcp__ssh__execute-command',
        'mcp__ssh__upload',
        'mcp__ssh__download',
      ]),
    );
  });

  test('cursorAllowEntries lists ssh tools', () {
    expect(
      SessionSshMcpPolicy.cursorAllowEntries,
      containsAll([
        'Mcp(ssh:list-servers)',
        'Mcp(ssh:execute-command)',
        'Mcp(ssh:upload)',
        'Mcp(ssh:download)',
      ]),
    );
  });
}
