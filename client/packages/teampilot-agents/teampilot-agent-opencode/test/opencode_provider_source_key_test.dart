import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_opencode/teampilot_agent_opencode.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('every provider shares the CLI catalog source', () {
    const capability = OpencodeProviderCapability();
    const provider = AppProviderConfig(
      id: 'opencode-go',
      cli: AgentId('opencode'),
      name: 'OpenCode Go',
    );
    expect(
      capability.modelCatalogSourceKey(
        provider: provider,
        providerId: 'opencode-go',
      ),
      'opencode-cli',
    );
  });
}
