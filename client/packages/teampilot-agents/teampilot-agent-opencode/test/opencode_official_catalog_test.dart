import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_opencode/teampilot_agent_opencode.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('official row does not fall back to the stale static catalog', () {
    const official = AppProviderConfig(
      id: 'opencode',
      cli: AgentId('opencode'),
      name: 'OpenCode',
      category: AppProviderCategory.official,
      isOfficial: true,
    );
    final capability = OpencodeProviderHost();

    expect(
      capability.modelCandidates(
        provider: official,
        providerId: official.id,
        currentModel: '',
      ),
      isEmpty,
    );
  });
}
