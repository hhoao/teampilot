import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';

void main() {
  const mapper = ClaudeAcpToolCallMapper();

  test('Bash maps to the shell tool and a prose execute title does not', () {
    final bash = mapper.mapToolCall(
      name: 'execute',
      title: 'Bash',
      args: const {'command': 'ls'},
    );

    expect(bash?.toolName, 'bash');
    expect(
      mapper.mapToolCall(
        name: 'execute',
        title: 'Run tests',
        args: const {'command': 'dart test'},
      ),
      isNull,
    );
  });

  test('agent, task, and workflow keep their names', () {
    expect(
      mapper.mapToolCall(name: 'agent', title: 'Explore')?.toolName,
      'agent',
    );
    expect(
      mapper.mapToolCall(name: 'other', title: 'Workflow')?.toolName,
      'Workflow',
    );
  });
}
