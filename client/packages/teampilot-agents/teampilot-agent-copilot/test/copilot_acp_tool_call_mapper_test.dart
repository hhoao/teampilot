import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_copilot/teampilot_agent_copilot.dart';

void main() {
  test('Copilot does not guess an ACP execute kind into bash', () {
    expect(
      const CopilotAcpToolCallMapper().mapToolCall(
        name: 'execute',
        title: 'Run tests',
        args: const {'command': 'dart test'},
      ),
      isNull,
    );
  });
}
