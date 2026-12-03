import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_antigravity/teampilot_agent_antigravity.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('official row does not fall back to the stale static catalog', () {
    const official = AppProviderConfig(
      id: 'antigravity',
      cli: AgentId('antigravity'),
      name: 'Antigravity',
      category: AppProviderCategory.official,
      isOfficial: true,
    );
    const capability = AntigravityProviderCapability();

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
