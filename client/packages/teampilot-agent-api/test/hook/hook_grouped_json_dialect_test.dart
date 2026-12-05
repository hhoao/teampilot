import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  const claude = ClaudeFamilyHooksJsonDialect();

  test(
    'claude: settings.json hooks map with matcher group and command/http',
    () {
      const json = '''
{
  "apiKeyHelper": {"enabled": true},
  "hooks": {
    "PreToolUse": [
      {"matcher": "Bash", "hooks": [
        {"type": "command", "command": "bash /x/guard.sh", "timeout": 5,
         "if": "Bash(rm *)", "async": true},
        {"type": "http", "url": "http://127.0.0.1:1/h", "headers": {"X-A": "b"}}
      ]}
    ]
  }
}''';
      final warnings = <String>[];
      final entries = claude.parseJson(json, warnings);
      expect(warnings, isEmpty);
      expect(entries, hasLength(2));
      final cmd = entries[0];
      expect(cmd.nativeEvent, 'PreToolUse');
      expect(cmd.matcher, 'Bash');
      expect(cmd.type, 'command');
      expect(cmd.command, 'bash /x/guard.sh');
      expect(cmd.timeoutSec, 5);
      expect(cmd.native, {'if': 'Bash(rm *)', 'async': true});
      expect(cmd.unsupportedFields, containsAll(['if', 'async']));
      final http = entries[1];
      expect(http.type, 'http');
      expect(http.url, 'http://127.0.0.1:1/h');
      expect(http.headers, {'X-A': 'b'});
    },
  );

  test('claude: pasted hooks-only fragment works (no top-level hooks key)', () {
    const json =
        '{"Stop": [{"hooks": [{"type": "command", "command": "echo done"}]}]}';
    final warnings = <String>[];
    final entries = claude.parseJson(json, warnings);
    expect(entries.single.nativeEvent, 'Stop');
    expect(entries.single.command, 'echo done');
  });

  test('claude: mcp_tool/prompt/agent handlers warn and are skipped', () {
    const json = '''
{"hooks": {"Stop": [
  {"hooks": [
    {"type": "command", "command": "echo a"},
    {"type": "prompt", "prompt": "is it ok?"},
    {"type": "mcp_tool", "server": "x", "tool": "y"},
    {"type": "agent", "prompt": "check"}
  ]}
]}}''';
    final warnings = <String>[];
    final entries = claude.parseJson(json, warnings);
    expect(entries, hasLength(1));
    expect(
      warnings,
      containsAll([
        'hook_import_type_unsupported_prompt',
        'hook_import_type_unsupported_mcp_tool',
        'hook_import_type_unsupported_agent',
      ]),
    );
  });
}
