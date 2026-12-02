import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_gemini/teampilot_agent_gemini.dart';

void main() {
  test('Gemini does not guess an ACP execute kind into bash', () {
    expect(
      const GeminiAcpToolCallMapper().mapToolCall(
        name: 'execute',
        title: 'Run tests',
        args: const {'command': 'dart test'},
      ),
      isNull,
    );
  });
}
