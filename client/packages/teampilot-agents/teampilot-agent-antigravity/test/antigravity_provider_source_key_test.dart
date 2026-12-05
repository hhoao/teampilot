import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_antigravity/teampilot_agent_antigravity.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('every provider shares the CLI catalog source', () {
    const capability = AntigravityProviderCapability();
    const official = AppProviderConfig(
      id: 'official',
      cli: AgentId('antigravity'),
      name: 'Antigravity',
    );
    const second = AppProviderConfig(
      id: 'second',
      cli: AgentId('antigravity'),
      name: 'Second',
    );
    expect(
      capability.modelCatalogSourceKey(
        provider: official,
        providerId: 'official',
      ),
      'antigravity-cli',
    );
    expect(
      capability.modelCatalogSourceKey(provider: second, providerId: 'second'),
      'antigravity-cli',
      reason: 'the key does not depend on the provider or its id',
    );
    expect(
      capability.modelCatalogSourceKey(provider: null, providerId: 'anything'),
      'antigravity-cli',
    );
  });
}
