import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_codex/teampilot_agent_codex.dart';

void main() {
  test('official row does not fall back to a static catalog', () {
    const official = AppProviderConfig(
      id: 'openai-official',
      cli: AgentId('codex'),
      name: 'OpenAI Official',
      category: AppProviderCategory.official,
      isOfficial: true,
    );
    final capability = CodexProviderHost();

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
