import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('Claude OAuth provider uses aliases and static ids', () {
    const provider = AppProviderConfig(
      id: 'claude-official',
      cli: AgentId('claude'),
      name: 'Claude Official',
      category: AppProviderCategory.official,
      isOfficial: true,
      config: {'env': {}},
    );
    final capability = ClaudeProviderCapability();
    final models = capability.modelCandidates(
      provider: provider,
      providerId: provider.id,
      currentModel: '',
    );

    expect(models, contains('sonnet'));
    expect(models, contains('claude-sonnet-5'));
    expect(models, contains('claude-opus-4-8'));
  });

  test('Claude capability is refreshable', () {
    expect(
      ClaudeProviderCapability(),
      isA<RefreshableProviderModelCapability>(),
    );
  });
}
