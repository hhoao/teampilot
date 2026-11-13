import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('metadata carries presentation keys', () {
    const meta = AgentMetadata(
      displayName: 'X',
      icon: 'x.svg',
      hookSupport: {},
      providerPersistenceStrategy: 'default',
      usageCategory: 'cli',
      transport: {'pty'},
      iconKey: 'x',
      usageColor: 0xFF112233,
    );
    expect(meta.iconKey, 'x');
    expect(meta.usageColor, 0xFF112233);
  });
}
