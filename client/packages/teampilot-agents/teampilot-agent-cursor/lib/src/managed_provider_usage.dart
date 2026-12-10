import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import 'cursor_home_layout.dart';

/// Cursor's balance & usage contribution.
class CursorManagedProviderUsageCapability
    implements ManagedProviderUsageCapability {
  const CursorManagedProviderUsageCapability();

  @override
  List<ManagedProviderPreset> get presets => _cursorPresets;

  @override
  List<ManagedProviderUsageQuery> get queries => const [HttpJsonMappingQuery()];

  @override
  ManagedProviderCliCredentialReader? get credentialReader =>
      const CursorCliCredentialReader();
}

final List<ManagedProviderPreset> _cursorPresets = List.unmodifiable([
  ManagedProviderPreset(
    id: 'cursor',
    labelKey: 'cursor.displayName',
    hintKey: 'cursor.managedProviderCredentialsHint',
    appProviderPresetIds: const ['cursor-account'],
    template: ManagedProvider(
      id: '',
      name: 'Cursor',
      kind: ManagedProviderKind.subscriptionQuota,
      queryId: httpJsonMappingQueryId,
      credentialSource: const ManagedProviderCliLogin(
        cli: AgentId('cursor'),
        rowId: '',
      ),
      endpointConfig: ManagedProviderEndpointConfig(
        url: 'https://cursor.com/api/usage-summary',
        credentialName: 'Cookie',
        credentialTemplate:
            'WorkosCursorSessionToken={accountId}::{accessToken}',
        headers: const {
          'Accept': 'application/json',
          'Origin': 'https://cursor.com',
          'Referer': 'https://cursor.com/dashboard',
        },
        windows: const [
          ManagedProviderUsageWindow(
            label: 'Plan',
            used: r'$.individualUsage.plan.totalPercentUsed',
            unit: '%',
            resetsAt: r'$.billingCycleEnd',
          ),
          ManagedProviderUsageWindow(
            label: 'Auto',
            used: r'$.individualUsage.plan.autoPercentUsed',
            unit: '%',
          ),
          ManagedProviderUsageWindow(
            label: 'API',
            used: r'$.individualUsage.plan.apiPercentUsed',
            unit: '%',
          ),
          ManagedProviderUsageWindow(
            label: 'On-demand',
            used: r'$.individualUsage.onDemand.used',
            total: r'$.individualUsage.onDemand.limit',
          ),
          ManagedProviderUsageWindow(
            label: 'Team',
            used: r'$.teamUsage.pooled.used',
            total: r'$.teamUsage.pooled.limit',
            resetsAt: r'$.billingCycleEnd',
          ),
        ],
      ),
    ),
  ),
]);

/// Reads the Cursor CLI session file (and `cli-config.json` fallback) for a
/// provider row.
class CursorCliCredentialReader implements ManagedProviderCliCredentialReader {
  const CursorCliCredentialReader();

  @override
  Future<ProviderCredentialScope?> read({
    required AgentWritableFileSystem fs,
    required String basePath,
    required AppProviderConfig row,
  }) async {
    final layout = CursorHomeLayout(pathContext: fs.pathContext);
    final isolatedHome = fs.pathContext.join(
      basePath,
      'providers',
      'cursor',
      row.id.trim(),
      'home',
    );
    final auth = await readOfficialCredentialJson(
      fs,
      layout.authJson(isolatedHome),
    );
    final access = '${auth?['accessToken'] ?? ''}'.trim();
    if (access.isEmpty) return null;
    final fromAuth = '${auth?['userId'] ?? ''}'.trim();
    if (fromAuth.isNotEmpty) {
      return ManagedProviderAccessTokenScope(
        accessToken: access,
        accountId: fromAuth,
      );
    }
    final cliConfig = await readOfficialCredentialJson(
      fs,
      layout.cliConfig(isolatedHome),
    );
    final authInfo = cliConfig?['authInfo'];
    final fromCli = authInfo is Map ? '${authInfo['userId'] ?? ''}'.trim() : '';
    return ManagedProviderAccessTokenScope(
      accessToken: access,
      accountId: fromCli.isEmpty ? null : fromCli,
    );
  }
}
