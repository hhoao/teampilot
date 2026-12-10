import 'dart:convert';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import 'provider/acp_token_seed.dart';

/// Antigravity's balance & usage contribution.
///
/// The official row signs in with a Google account through the ACP adapter; the
/// account's token is the only credential the quota endpoints accept, so this
/// preset reads the CLI login instead of asking for a secret.
class AntigravityManagedProviderUsageCapability
    implements ManagedProviderUsageCapability {
  const AntigravityManagedProviderUsageCapability();

  @override
  List<ManagedProviderPreset> get presets => _antigravityPresets;

  @override
  List<ManagedProviderUsageQuery> get queries => const [
    AntigravityQuotaQuery(),
  ];

  @override
  ManagedProviderCliCredentialReader? get credentialReader =>
      const AntigravityCliCredentialReader();
}

final List<ManagedProviderPreset> _antigravityPresets = List.unmodifiable([
  ManagedProviderPreset(
    id: 'antigravity',
    labelKey: 'antigravity.displayName',
    hintKey: 'antigravity.managedProviderCredentialsHint',
    appProviderPresetIds: const ['antigravity'],
    template: ManagedProvider(
      id: '',
      name: 'Antigravity',
      kind: ManagedProviderKind.subscriptionQuota,
      queryId: antigravityQuotaQueryId,
      credentialSource: const ManagedProviderCliLogin(
        cli: AgentId('antigravity'),
        rowId: '',
      ),
      websiteUrl: 'https://antigravity.google',
      endpointConfig: ManagedProviderEndpointConfig(
        url: antigravityQuotaUrl,
        method: 'POST',
      ),
    ),
  ),
]);

/// Stable id of this engine, matched against [ManagedProvider.queryId].
const antigravityQuotaQueryId = 'antigravity-quota';

/// Quota summary endpoint the `agy` CLI itself calls.
const antigravityQuotaUrl =
    'https://daily-cloudcode-pa.googleapis.com/v1internal:'
    'retrieveUserQuotaSummary';

const _loadCodeAssistUrl =
    'https://daily-cloudcode-pa.googleapis.com/v1internal:loadCodeAssist';

/// Mirrors the CLI's own user agent: the daily host answers with the CLI's
/// quota only for a CLI-shaped agent, and with the IDE's (misleading) numbers
/// otherwise. Bump the version when the CLI's protocol changes.
const _cliUserAgent =
    'antigravity/cli/1.5.20 (aidev_client; auth_method=consumer)';

/// Google-account quota for Antigravity.
///
/// Two calls: `loadCodeAssist` yields the Cloud AI Companion project the quota
/// is billed against, then `retrieveUserQuotaSummary` returns one bucket per
/// model group and window. `remainingFraction` is 0..1; the UI shows used
/// percent, so the engine converts here rather than in the app.
class AntigravityQuotaQuery implements ManagedProviderUsageQuery {
  const AntigravityQuotaQuery();

  @override
  String get id => antigravityQuotaQueryId;

  @override
  Future<ProviderUsageSnapshot> fetch(
    ManagedProvider provider,
    ManagedProviderQueryContext context,
  ) async {
    final accessToken = await _accessToken(provider, context);
    final project = await _project(context, accessToken);
    final summary = await _fetchJson(
      context,
      antigravityQuotaUrl,
      accessToken,
      project.isEmpty ? const <String, Object?>{} : {'project': project},
    );
    final measures = _measures(summary);
    if (measures.isEmpty) {
      throw const ManagedProviderUsageQueryError(
        ManagedProviderUsageQueryErrorCode.responseParseFailed,
      );
    }
    return ProviderUsageSnapshot(
      providerId: provider.id,
      status: ProviderUsageStatus.ready,
      measures: measures,
      fetchedAt: context.now.millisecondsSinceEpoch,
    );
  }

  Future<String> _accessToken(
    ManagedProvider provider,
    ManagedProviderQueryContext context,
  ) async {
    late final ProviderCredentialScope? scope;
    try {
      scope = await context.credentials.resolve(provider);
    } on ManagedProviderUsageQueryError {
      rethrow;
    } on Object {
      throw const ManagedProviderUsageQueryError(
        ManagedProviderUsageQueryErrorCode.missingCredential,
      );
    }
    final token = scope?.valueFor('accessToken')?.trim() ?? '';
    if (token.isEmpty) {
      throw const ManagedProviderUsageQueryError(
        ManagedProviderUsageQueryErrorCode.missingCredential,
      );
    }
    return token;
  }

  /// Best effort: some accounts have no Cloud AI Companion project and the
  /// summary call still answers for them. A failed lookup must not mask the
  /// quota error that follows.
  Future<String> _project(
    ManagedProviderQueryContext context,
    String accessToken,
  ) async {
    final Map<String, Object?> json;
    try {
      json = await _fetchJson(context, _loadCodeAssistUrl, accessToken, const {
        'metadata': {'ideType': 'ANTIGRAVITY'},
      });
    } on ManagedProviderUsageQueryError {
      return '';
    }
    final raw = json['cloudaicompanionProject'];
    if (raw is String) return raw.trim();
    if (raw is Map) return '${raw['id'] ?? ''}'.trim();
    return '';
  }

  Future<Map<String, Object?>> _fetchJson(
    ManagedProviderQueryContext context,
    String url,
    String accessToken,
    Map<String, Object?> body,
  ) async {
    final ProviderUsageHttpResponse response;
    try {
      response = await context.http.send(
        ProviderUsageHttpRequest(
          method: 'POST',
          uri: Uri.parse(url),
          headers: {
            'Accept': 'application/json',
            'Content-Type': 'application/json',
            'User-Agent': _cliUserAgent,
            'Authorization': 'Bearer $accessToken',
          },
          body: jsonEncode(body),
        ),
      );
    } on ManagedProviderUsageQueryError {
      rethrow;
    } on Object {
      throw const ManagedProviderUsageQueryError(
        ManagedProviderUsageQueryErrorCode.networkFailed,
      );
    }
    throwOfficialHttpStatus(response.statusCode);
    return decodeOfficialJsonObject(response.body);
  }

  static List<ProviderUsageMeasure> _measures(Map<String, Object?> json) {
    final groups = json['groups'];
    if (groups is! List) return const [];
    final measures = <ProviderUsageMeasure>[];
    for (final group in groups) {
      if (group is! Map) continue;
      final groupLabel = _groupLabel('${group['displayName'] ?? ''}');
      final buckets = group['buckets'];
      if (buckets is! List) continue;
      for (final bucket in buckets) {
        if (bucket is! Map) continue;
        if (bucket['disabled'] == true) continue;
        final fraction = readOfficialPercent(bucket['remainingFraction']);
        if (fraction == null || !fraction.isFinite) continue;
        final remaining = fraction.clamp(0, 1);
        measures.add(
          ProviderUsageMeasure(
            label: _label(groupLabel, '${bucket['window'] ?? ''}'),
            kind: ProviderUsageMeasureKind.quota,
            used: formatOfficialPercent((1 - remaining) * 100),
            total: '100',
            remaining: formatOfficialPercent(remaining * 100),
            unit: '%',
            resetsAt: parseOfficialResetAt(bucket['resetTime']),
          ),
        );
      }
    }
    return measures;
  }

  static String _groupLabel(String displayName) {
    final lower = displayName.toLowerCase();
    if (lower.contains('gemini')) return 'Gemini';
    if (lower.contains('claude')) return 'Claude/GPT';
    return displayName.trim();
  }

  static String _label(String group, String window) {
    final windowLabel = switch (window.trim().toUpperCase()) {
      'WEEKLY' => 'Weekly',
      '5-HOUR' || '5H' || 'FIVE_HOUR' => '5h',
      final other => other.isEmpty ? '' : other.toLowerCase(),
    };
    if (group.isEmpty) return windowLabel.isEmpty ? 'Quota' : windowLabel;
    return windowLabel.isEmpty ? group : '$group $windowLabel';
  }
}

/// Reads the Google account token the ACP adapter stores for a provider row.
///
/// The adapter keeps its consumer token at
/// `<cli-login>/antigravity/<row>/home/.gemini/antigravity-acp/acp_token.json`
/// (the same file the login dialog verifies and the session home is seeded
/// from). It is the ACP login's own store, separate from the host keyring.
class AntigravityCliCredentialReader
    implements ManagedProviderCliCredentialReader {
  const AntigravityCliCredentialReader();

  @override
  Future<ProviderCredentialScope?> read({
    required AgentWritableFileSystem fs,
    required String basePath,
    required AppProviderConfig row,
  }) async {
    final rowId = row.id.trim();
    if (rowId.isEmpty) return null;
    final path = fs.pathContext.join(
      basePath,
      'cli-login',
      'antigravity',
      antigravityLoginSegment(rowId),
      'home',
      '.gemini',
      'antigravity-acp',
      antigravityAcpTokenFileName,
    );
    final json = await readOfficialCredentialJson(fs, path);
    if (json == null) return null;
    // The adapter wraps the token in a `token` object; accept a flat file too
    // because the format is not documented and older builds wrote it flat.
    final nested = json['token'];
    final source = nested is Map ? nested : json;
    final accessToken =
        '${source['access_token'] ?? source['accessToken'] ?? ''}'.trim();
    if (accessToken.isEmpty) return null;
    return ManagedProviderAccessTokenScope(accessToken: accessToken);
  }
}
