import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import 'provider/codebuddy_auth_store.dart';

/// CodeBuddy's balance & usage contribution.
class CodebuddyManagedProviderUsageCapability
    implements ManagedProviderUsageCapability {
  const CodebuddyManagedProviderUsageCapability();

  @override
  List<ManagedProviderPreset> get presets => _codebuddyPresets;

  @override
  List<ManagedProviderUsageQuery> get queries => const [
    CodebuddyCreditsUsageQuery(),
  ];

  @override
  ManagedProviderCliCredentialReader? get credentialReader =>
      const CodebuddyCliCredentialReader();
}

final List<ManagedProviderPreset> _codebuddyPresets = List.unmodifiable([
  ManagedProviderPreset(
    id: 'codebuddy',
    labelKey: 'codebuddy.displayName',
    hintKey: 'codebuddy.managedProviderHint',
    appProviderPresetIds: const ['codebuddy'],
    template: ManagedProvider(
      id: '',
      name: 'CodeBuddy',
      kind: ManagedProviderKind.apiBalance,
      queryId: codebuddyCreditsQueryId,
      credentialSource: const ManagedProviderCliLogin(
        cli: AgentId('codebuddy'),
        rowId: '',
      ),
      endpointConfig: ManagedProviderEndpointConfig(
        url:
            'https://www.codebuddy.cn/billing/meter/'
            'get-user-resource-summary',
        method: 'POST',
        credentialName: 'Authorization',
        credentialField: 'accessToken',
        credentialPrefix: 'Bearer ',
      ),
      displayConfig: ManagedProviderDisplayConfig(
        unit: 'credits',
        decimalPlaces: 2,
      ),
    ),
  ),
]);

/// Reads the row's CLI login document, exposing both the bearer token and the
/// account realm the query must target.
class CodebuddyCliCredentialReader
    implements ManagedProviderCliCredentialReader {
  const CodebuddyCliCredentialReader();

  @override
  Future<ProviderCredentialScope?> read({
    required AgentWritableFileSystem fs,
    required String basePath,
    required AppProviderConfig row,
  }) async {
    final store = CodebuddyAuthStore(
      fs: fs,
      basePath: basePath,
      pathContext: fs.pathContext,
    );
    final auth = await store.readProviderAuth(row.id);
    final accessToken = store.accessTokenFor(auth);
    if (accessToken == null) return null;
    final domain = auth?['domain']?.toString().trim() ?? '';
    return ManagedProviderCredentialScope({
      'accessToken': accessToken,
      if (domain.isNotEmpty) 'domain': domain,
    });
  }
}

/// Stable id of this engine, matched against [ManagedProvider.queryId].
const codebuddyCreditsQueryId = 'codebuddy-credits';

/// CodeBuddy credit balance.
///
/// The account realm lives in the CLI's per-provider auth document, so the
/// request host is read from the credential scope instead of a fixed preset
/// URL. The endpoint only needs the bearer token; `X-User-Id` is optional.
class CodebuddyCreditsUsageQuery implements ManagedProviderUsageQuery {
  const CodebuddyCreditsUsageQuery();

  static const _summaryPath = '/billing/meter/get-user-resource-summary';

  /// Realms shipped by the CodeBuddy CLI product config. Anything else in a
  /// tampered auth file is refused rather than sent to an arbitrary host.
  static const _allowedDomains = <String>{
    'www.codebuddy.cn',
    'www.codebuddy.ai',
    'copilot.tencent.com',
    'staging-copilot.tencent.com',
    'staging-codebuddy.tencent.com',
    'www.workbuddy.cn',
    'www.workbuddy.ai',
  };

  @override
  String get id => codebuddyCreditsQueryId;

  @override
  Future<ProviderUsageSnapshot> fetch(
    ManagedProvider provider,
    ManagedProviderQueryContext context,
  ) async {
    ProviderCredentialScope? scope;
    try {
      scope = await context.credentials.resolve(provider);
    } on Object {
      scope = null;
    }
    final accessToken = scope?.valueFor('accessToken')?.trim() ?? '';
    if (accessToken.isEmpty) {
      throw const ManagedProviderUsageQueryError(
        ManagedProviderUsageQueryErrorCode.missingCredential,
      );
    }
    final uri = _summaryUri(scope?.valueFor('domain'));
    if (uri == null) {
      throw const ManagedProviderUsageQueryError(
        ManagedProviderUsageQueryErrorCode.unsupported,
      );
    }

    final request = ProviderUsageHttpRequest(
      method: 'POST',
      uri: uri,
      headers: {
        'authorization': 'Bearer $accessToken',
        'content-type': 'application/json',
      },
      body: '{}',
    );

    late final ProviderUsageHttpResponse response;
    try {
      response = await context.http.send(request);
    } on ManagedProviderUsageQueryError {
      rethrow;
    } on Object {
      throw const ManagedProviderUsageQueryError(
        ManagedProviderUsageQueryErrorCode.networkFailed,
      );
    }
    throwOfficialHttpStatus(response.statusCode);

    final json = decodeOfficialJsonObject(response.body);
    final code = json['code'];
    if (code is num && code.toInt() != 0) {
      throw const ManagedProviderUsageQueryError(
        ManagedProviderUsageQueryErrorCode.responseParseFailed,
      );
    }
    final data = json['data'];
    final remaining = data is Map ? _decimalText(data['TotalCredits']) : null;
    if (remaining == null) {
      throw const ManagedProviderUsageQueryError(
        ManagedProviderUsageQueryErrorCode.responseParseFailed,
      );
    }

    return ProviderUsageSnapshot(
      providerId: provider.id,
      status: ProviderUsageStatus.ready,
      measures: [
        ProviderUsageMeasure(
          label: 'Credits',
          kind: ProviderUsageMeasureKind.balance,
          remaining: remaining,
          unit: 'credits',
        ),
      ],
      fetchedAt: context.now.millisecondsSinceEpoch,
    );
  }

  static Uri? _summaryUri(String? rawDomain) {
    final domain = rawDomain?.trim().toLowerCase() ?? '';
    if (!_allowedDomains.contains(domain)) return null;
    return Uri(scheme: 'https', host: domain, path: _summaryPath);
  }

  static String? _decimalText(Object? raw) {
    if (raw is String) {
      final trimmed = raw.trim();
      if (RegExp(r'^-?\d+(?:\.\d+)?$').hasMatch(trimmed)) return trimmed;
      return null;
    }
    if (raw is num && raw.isFinite) return raw.toString();
    return null;
  }
}
