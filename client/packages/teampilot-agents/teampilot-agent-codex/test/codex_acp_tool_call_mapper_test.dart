import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_codex/teampilot_agent_codex.dart';

void main() {
  const mapper = CodexAcpToolCallMapper();

  test('exec_command and shell_command keep Codex names', () {
    expect(
      mapper
          .mapToolCall(
            name: 'exec_command',
            title: 'Run',
            args: const {'cmd': 'ls'},
          )
          ?.toolName,
      'exec_command',
    );
    expect(
      mapper
          .mapToolCall(
            name: 'execute',
            title: 'shell_command',
            args: const {'command': 'pwd'},
          )
          ?.toolName,
      'shell_command',
    );
  });

  test('an ACP execute kind is not rewritten to bash', () {
    expect(
      mapper.mapToolCall(
        name: 'execute',
        title: 'Run tests',
        args: const {'command': 'dart test'},
      ),
      isNull,
    );
  });
}
