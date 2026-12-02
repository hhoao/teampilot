import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_codebuddy/teampilot_agent_codebuddy.dart';

void main() {
  test('CodeBuddy does not guess an ACP execute kind into bash', () {
    expect(
      const CodebuddyAcpToolCallMapper().mapToolCall(
        name: 'execute',
        title: 'Run tests',
        args: const {'command': 'dart test'},
      ),
      isNull,
    );
  });
}
