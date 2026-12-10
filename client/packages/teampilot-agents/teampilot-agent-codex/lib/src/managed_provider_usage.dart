import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

/// Codex's balance & usage contribution.
class CodexManagedProviderUsageCapability
    implements ManagedProviderUsageCapability {
  const CodexManagedProviderUsageCapability();

  @override
  List<ManagedProviderPreset> get presets => _codexPresets;

  @override
  List<ManagedProviderUsageQuery> get queries => const [HttpJsonMappingQuery()];

  @override
  ManagedProviderCliCredentialReader? get credentialReader =>
      const CodexCliCredentialReader();
}

final List<ManagedProviderPreset> _codexPresets = List.unmodifiable([
  ManagedProviderPreset(
    id: 'codex',
    labelKey: 'codex.displayName',
    hintKey: 'codex.managedProviderCredentialsHint',
    appProviderPresetIds: const ['openai-official'],
    template: ManagedProvider(
      id: '',
      name: 'Codex',
      kind: ManagedProviderKind.subscriptionQuota,
      queryId: httpJsonMappingQueryId,
      credentialSource: const ManagedProviderCliLogin(
        cli: AgentId('codex'),
        rowId: '',
      ),
      endpointConfig: ManagedProviderEndpointConfig(
        url: 'https://chatgpt.com/backend-api/wham/usage',
        credentialField: 'accessToken',
        credentialName: 'Authorization',
        credentialPrefix: 'Bearer ',
        headers: const {
          'User-Agent': 'codex-cli',
          'Accept': 'application/json',
          'ChatGPT-Account-Id': '{accountId}',
        },
        windows: const [
          ManagedProviderUsageWindow(
            label: '5h',
            used: r'$.rate_limit.primary_window.used_percent',
            resetsAt: r'$.rate_limit.primary_window.reset_at',
            unit: '%',
          ),
          ManagedProviderUsageWindow(
            label: 'Weekly',
            used: r'$.rate_limit.secondary_window.used_percent',
            resetsAt: r'$.rate_limit.secondary_window.reset_at',
            unit: '%',
          ),
          ManagedProviderUsageWindow(
            label: 'Monthly',
            used: r'$.spend_control.individual_limit.used_percent',
            resetsAt: r'$.spend_control.individual_limit.reset_at',
            unit: '%',
          ),
        ],
      ),
    ),
  ),
]);

/// Reads Codex's `auth.json` for a provider row.
class CodexCliCredentialReader implements ManagedProviderCliCredentialReader {
  const CodexCliCredentialReader();

  @override
  Future<ProviderCredentialScope?> read({
    required AgentWritableFileSystem fs,
    required String basePath,
    required AppProviderConfig row,
  }) async {
    final path = fs.pathContext.join(
      basePath,
      'providers',
      'codex',
      row.id.trim(),
      'auth.json',
    );
    final json = await readOfficialCredentialJson(fs, path);
    if (json == null) return null;
    final mode = json['auth_mode']?.toString().trim();
    if (mode != null && mode.isNotEmpty && mode != 'chatgpt') return null;
    final rawTokens = json['tokens'];
    final tokens = rawTokens is Map
        ? rawTokens.map((key, value) => MapEntry(key.toString(), value))
        : const <String, Object?>{};
    final access = '${tokens['access_token'] ?? json['access_token'] ?? ''}'
        .trim();
    if (access.isEmpty) return null;
    final account = '${tokens['account_id'] ?? json['account_id'] ?? ''}'
        .trim();
    return ManagedProviderAccessTokenScope(
      accessToken: access,
      accountId: account.isEmpty ? null : account,
    );
  }
}
