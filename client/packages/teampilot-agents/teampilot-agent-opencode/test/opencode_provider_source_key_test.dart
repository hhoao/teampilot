import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_opencode/teampilot_agent_opencode.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('every provider shares the CLI catalog source', () {
    const capability = OpencodeProviderCapability();
    const go = AppProviderConfig(
      id: 'opencode-go',
      cli: AgentId('opencode'),
      name: 'OpenCode Go',
    );
    const zen = AppProviderConfig(
      id: 'opencode-zen',
      cli: AgentId('opencode'),
      name: 'OpenCode Zen',
    );
    expect(
      capability.modelCatalogSourceKey(provider: go, providerId: 'opencode-go'),
      'opencode-cli',
    );
    expect(
      capability.modelCatalogSourceKey(
        provider: zen,
        providerId: 'opencode-zen',
      ),
      'opencode-cli',
      reason: 'the key does not depend on the provider or its id',
    );
    expect(
      capability.modelCatalogSourceKey(provider: null, providerId: 'anything'),
      'opencode-cli',
    );
  });
}
