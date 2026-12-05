import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_antigravity/teampilot_agent_antigravity.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('every provider shares the CLI catalog source', () {
    const capability = AntigravityProviderCapability();
    const provider = AppProviderConfig(
      id: 'official',
      cli: AgentId('antigravity'),
      name: 'Antigravity',
    );
    expect(
      capability.modelCatalogSourceKey(
        provider: provider,
        providerId: 'official',
      ),
      'antigravity-cli',
    );
  });
}
