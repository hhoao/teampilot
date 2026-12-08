import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  ProviderCapability? provider(String cli) =>
      AgentCatalog.instance.capability<ProviderCapability>(AgentId(cli));

  test('only CLIs that read the model contextWindow key offer the editor', () {
    for (final cli in ['codex', 'qoder', 'qoder-cn', 'opencode']) {
      expect(
        providerSupportsContextWindowOverride(provider(cli)),
        isTrue,
        reason: '$cli writes the per-model window into its launch config',
      );
    }
    for (final cli in [
      'claude',
      'cursor',
      'antigravity',
      'codebuddy',
      'grok',
      'gemini',
    ]) {
      expect(
        providerSupportsContextWindowOverride(provider(cli)),
        isFalse,
        reason: '$cli ignores the provider contextWindow key',
      );
    }
  });

  test('a CLI without a reported window returns null, not zero', () {
    expect(
      providerReportedContextWindow(
        provider('claude'),
        providerId: 'claude-official',
        modelId: 'sonnet',
      ),
      isNull,
    );
  });

  test('grok reports no window before its catalog is loaded', () {
    expect(
      providerReportedContextWindow(
        provider('grok'),
        providerId: 'xai',
        modelId: 'grok-4.7',
      ),
      isNull,
    );
  });
}
