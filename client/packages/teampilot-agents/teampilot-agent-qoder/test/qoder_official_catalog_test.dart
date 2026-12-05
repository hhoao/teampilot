import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_qoder/teampilot_agent_qoder.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('official row does not fall back to the stale static catalog', () {
    const official = AppProviderConfig(
      id: 'qoder',
      cli: AgentId('qoder'),
      name: 'Qoder',
      category: AppProviderCategory.official,
      isOfficial: true,
    );
    const capability = QoderProviderCapability();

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
