import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('runtime exports the canonical AgentId', () {
    const id = AgentId('fake');
    expect(id.value, 'fake');
    expect(id.isValid, isTrue);
  });
}
