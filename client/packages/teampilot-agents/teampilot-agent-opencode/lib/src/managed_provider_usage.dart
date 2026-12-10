import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// OpenCode's balance & usage contribution.
class OpencodeManagedProviderUsageCapability
    implements ManagedProviderUsageCapability {
  const OpencodeManagedProviderUsageCapability();

  @override
  List<ManagedProviderPreset> get presets => _opencodePresets;

  @override
  List<ManagedProviderUsageQuery> get queries => const [HttpJsonMappingQuery()];

  @override
  ManagedProviderCliCredentialReader? get credentialReader => null;
}

final List<ManagedProviderPreset> _opencodePresets = List.unmodifiable([
  ManagedProviderPreset(
    id: 'opencode-go',
    labelKey: 'opencode.managedProviderGoLabel',
    hintKey: 'opencode.managedProviderGoHint',
    template: ManagedProvider(
      id: '',
      name: 'OpenCode Go',
      kind: ManagedProviderKind.subscriptionQuota,
      queryId: httpJsonMappingQueryId,
      credentialSource: const ManagedProviderOwnSecret(secretRef: ''),
      endpointConfig: ManagedProviderEndpointConfig(
        url: 'https://opencode.ai/zen/go/v1/usage',
        method: 'GET',
        credentialName: 'Authorization',
        credentialField: 'apiKey',
        credentialPlacement: 'header',
        credentialPrefix: 'Bearer ',
        windows: const [
          ManagedProviderUsageWindow(
            label: '5h',
            used: r'$.usage.rolling.percent',
            resetsAt: r'$.usage.rolling.resetsAt',
            unit: '%',
          ),
          ManagedProviderUsageWindow(
            label: 'Weekly',
            used: r'$.usage.weekly.percent',
            resetsAt: r'$.usage.weekly.resetsAt',
            unit: '%',
          ),
          ManagedProviderUsageWindow(
            label: 'Monthly',
            used: r'$.usage.monthly.percent',
            resetsAt: r'$.usage.monthly.resetsAt',
            unit: '%',
          ),
        ],
      ),
    ),
  ),
]);
