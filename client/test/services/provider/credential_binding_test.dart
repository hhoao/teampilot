import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/services/provider/credential_binding.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

void main() {
  test('official claude defaults to linked binding', () {
    const provider = AppProviderConfig(
      id: 'default',
      cli: AgentId('claude'),
      name: 'Default',
      category: AppProviderCategory.official,
      config: {'env': {}},
    );
    expect(
      resolveCredentialBinding(provider, registry: AgentCatalog.instance),
      CredentialBindingKind.linked,
    );
  });

  test('explicit isolated binding is preserved', () {
    const provider = AppProviderConfig(
      id: 'default',
      cli: AgentId('claude'),
      name: 'Default',
      category: AppProviderCategory.official,
      config: {'env': {}, credentialBindingConfigKey: 'isolated'},
    );
    expect(
      resolveCredentialBinding(provider, registry: AgentCatalog.instance),
      CredentialBindingKind.isolated,
    );
  });

  test('custom third-party providers default to isolated', () {
    const provider = AppProviderConfig(
      id: 'packy',
      cli: AgentId('claude'),
      name: 'Packy',
      category: AppProviderCategory.thirdParty,
      config: {
        'env': {'ANTHROPIC_API_KEY': 'sk-test'},
      },
    );
    expect(isOfficialClaudeProvider(provider), isFalse);
    expect(
      resolveCredentialBinding(provider, registry: AgentCatalog.instance),
      CredentialBindingKind.isolated,
    );
  });
}
