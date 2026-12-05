import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_codex/teampilot_agent_codex.dart';

void main() {
  const codex = CodexHooksJsonDialect();

  test('codex: description top-level ignored, statusMessage into native', () {
    const json = '''
{
  "description": "team hooks",
  "hooks": {
    "SessionStart": [
      {"matcher": "startup", "hooks": [
        {"type": "command", "command": "python3 ~/.codex/hooks/s.py",
         "statusMessage": "Loading", "additionalContextLimit": 5000,
         "timeout": 30}
      ]}
    ]
  }
}''';
    final warnings = <String>[];
    final entries = codex.parseJson(json, warnings);
    expect(entries.single.nativeEvent, 'SessionStart');
    expect(entries.single.matcher, 'startup');
    expect(entries.single.timeoutSec, 30);
    expect(entries.single.native, {
      'statusMessage': 'Loading',
      'additionalContextLimit': 5000,
    });
  });
}
