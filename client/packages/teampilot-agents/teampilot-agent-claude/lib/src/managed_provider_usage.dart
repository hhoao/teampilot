import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

/// Claude Code's balance & usage contribution.
class ClaudeManagedProviderUsageCapability
    implements ManagedProviderUsageCapability {
  const ClaudeManagedProviderUsageCapability();

  @override
  List<ManagedProviderPreset> get presets => _claudePresets;

  @override
  List<ManagedProviderUsageQuery> get queries => const [HttpJsonMappingQuery()];

  @override
  ManagedProviderCliCredentialReader? get credentialReader =>
      const ClaudeCliCredentialReader();
}

final List<ManagedProviderPreset> _claudePresets = List.unmodifiable([
  ManagedProviderPreset(
    id: 'claude-code',
    labelKey: 'claude.displayName',
    hintKey: 'claude.managedProviderCredentialsHint',
    appProviderPresetIds: const ['claude-official'],
    template: ManagedProvider(
      id: '',
      name: 'Claude Code',
      kind: ManagedProviderKind.subscriptionQuota,
      queryId: httpJsonMappingQueryId,
      credentialSource: const ManagedProviderCliLogin(
        cli: AgentId('claude'),
        rowId: '',
      ),
      endpointConfig: ManagedProviderEndpointConfig(
        url: 'https://api.anthropic.com/api/oauth/usage',
        credentialField: 'accessToken',
        credentialName: 'Authorization',
        credentialPrefix: 'Bearer ',
        headers: const {
          'anthropic-beta': 'oauth-2025-04-20',
          'Accept': 'application/json',
          'User-Agent': 'claude-code/2.1.0',
        },
        windows: const [
          ManagedProviderUsageWindow(
            label: '5h',
            used: r'$.five_hour.utilization',
            resetsAt: r'$.five_hour.resets_at',
            unit: '%',
          ),
          ManagedProviderUsageWindow(
            label: 'Weekly',
            used: r'$.seven_day.utilization',
            resetsAt: r'$.seven_day.resets_at',
            unit: '%',
          ),
          ManagedProviderUsageWindow(
            label: 'Weekly Opus',
            used: r'$.seven_day_opus.utilization',
            resetsAt: r'$.seven_day_opus.resets_at',
            unit: '%',
          ),
          ManagedProviderUsageWindow(
            label: 'Weekly Sonnet',
            used: r'$.seven_day_sonnet.utilization',
            resetsAt: r'$.seven_day_sonnet.resets_at',
            unit: '%',
          ),
        ],
      ),
    ),
  ),
  ManagedProviderPreset(
    id: 'deepseek',
    labelKey: 'claude.quickPresetDeepSeek',
    hintKey: 'claude.quickPresetDeepSeekHint',
    appProviderPresetIds: const ['deepseek'],
    firstQuery: true,
    template: ManagedProvider(
      id: '',
      name: 'DeepSeek',
      kind: ManagedProviderKind.apiBalance,
      queryId: httpJsonMappingQueryId,
      credentialSource: const ManagedProviderOwnSecret(secretRef: ''),
      endpointConfig: ManagedProviderEndpointConfig(
        url: 'https://api.deepseek.com/user/balance',
        method: 'GET',
        windows: const [
          ManagedProviderUsageWindow(
            label: 'USD',
            remaining: r'$.balance_infos[0].total_balance',
          ),
          ManagedProviderUsageWindow(
            label: 'CNY',
            remaining: r'$.balance_infos[1].total_balance',
          ),
        ],
        credentialName: 'Authorization',
        credentialField: 'apiKey',
        credentialPlacement: 'header',
        credentialPrefix: 'Bearer ',
      ),
      displayConfig: ManagedProviderDisplayConfig(decimalPlaces: 2),
    ),
  ),
]);

/// Reads Claude Code's OAuth session file for a provider row.
class ClaudeCliCredentialReader implements ManagedProviderCliCredentialReader {
  const ClaudeCliCredentialReader();

  @override
  Future<ProviderCredentialScope?> read({
    required AgentWritableFileSystem fs,
    required String basePath,
    required AppProviderConfig row,
  }) async {
    final path = fs.pathContext.join(
      basePath,
      'providers',
      'claude',
      row.id.trim(),
      '.credentials.json',
    );
    final json = await readOfficialCredentialJson(fs, path);
    final oauth = json?['claudeAiOauth'];
    if (oauth is! Map) return null;
    final token = '${oauth['accessToken'] ?? ''}'.trim();
    if (token.isEmpty) return null;
    return ManagedProviderAccessTokenScope(accessToken: token);
  }
}
