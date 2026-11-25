import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('canonical AgentId is shared through contracts', () {
    const id = AgentId('fake');
    expect(id.value, 'fake');
    expect(id.isValid, isTrue);
  });
}
