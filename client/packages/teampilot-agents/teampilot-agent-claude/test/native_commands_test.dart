import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';

void main() {
  test('ClaudeNativeCommands exposes the four native slash commands', () {
    const cap = ClaudeNativeCommands();
    expect(cap, isA<NativeCommandCapability>());
    expect(cap.commands.map((c) => c.name).toList(), [
      'goal',
      'compact',
      'plan',
      'help',
    ]);
    expect(cap.commands.first.insertText, '/goal ');
    expect(cap.commands.last.insertText, '/help');
  });
}
