import 'package:teampilot_agent_api/teampilot_agent_api.dart';

ManagedProviderUsageWindow usageWindow({
  String label = 'Usage',
  String? remaining,
  String? total,
  String? used,
  String? unit,
  String? resetsAt,
  String? kind,
}) => ManagedProviderUsageWindow(
  label: label,
  remaining: remaining,
  total: total,
  used: used,
  unit: unit,
  resetsAt: resetsAt,
  kind: kind,
);

/// Builds the declarative mapping the `http-json` engine runs.
///
/// `credentialSource` is accepted only so legacy-shaped call sites stay
/// readable: the credential source now lives on the entry, not the mapping.
HttpJsonMappingConfig mappingConfig({
  String method = 'GET',
  required String url,
  String? responsePath,
  List<ManagedProviderUsageWindow>? windows,
  HttpJsonCredentialConfig? credential,
  String credentialSource = 'secret',
  String? credentialTemplate,
  String? credentialName,
  String credentialPlacement = 'header',
  Map<String, String> headers = const {},
  Map<String, Object?> body = const {},
  Duration? staleAfter = const Duration(minutes: 10),
}) => HttpJsonMappingConfig(
  method: method,
  url: url,
  responsePath: responsePath,
  windows: windows ?? [usageWindow(remaining: r'$.remaining')],
  credential: credential,
  credentialTemplate: credentialTemplate,
  credentialName: credentialName,
  credentialPlacement: credentialPlacement,
  headers: headers,
  body: body,
  staleAfter: staleAfter,
);

/// A provider entry that runs the declarative mapping against [config].
ManagedProvider providerForMapping(
  HttpJsonMappingConfig config, {
  String id = 'p1',
  String name = 'Example',
  ManagedProviderKind kind = ManagedProviderKind.customHttp,
  ManagedProviderCredentialSource credentialSource = const ManagedProviderOwnSecret(
    secretRef: 'managed-provider:p1',
  ),
}) => ManagedProvider(
  id: id,
  name: name,
  kind: kind,
  queryId: httpJsonMappingQueryId,
  credentialSource: credentialSource,
  endpointConfig: ManagedProviderEndpointConfig(
    url: config.url,
    method: config.method,
    responsePath: config.responsePath,
    credentialField: config.credential?.field,
    credentialName: config.credentialName ?? config.credential?.name,
    credentialPlacement: config.credentialPlacement,
    credentialPrefix: config.credential?.prefix,
    credentialTemplate: config.credentialTemplate,
    headers: config.headers,
    body: config.body,
    windows: config.windows,
  ),
);

/// Thin call adapter so engine tests keep the old `fetch(provider, …)` shape
/// while the engine itself takes a [ManagedProviderQueryContext].
class TestMappingQuery {
  TestMappingQuery({HttpJsonMappingConfig? config})
    : _query = HttpJsonMappingQuery(config: config);

  final HttpJsonMappingQuery _query;

  Future<ProviderUsageSnapshot> fetch(
    ManagedProvider provider, {
    required ProviderCredentialResolver credentials,
    required ProviderUsageHttpClient http,
    required DateTime now,
  }) => _query.fetch(
    provider,
    ManagedProviderQueryContext(
      fs: const UnusedAgentFileSystem(),
      basePath: '/base',
      credentials: credentials,
      http: http,
      now: now,
    ),
  );
}

/// The declarative engine never touches the filesystem; any call is a bug.
class UnusedAgentFileSystem implements AgentWritableFileSystem {
  const UnusedAgentFileSystem();

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
    'filesystem is not used by the http-json engine',
  );
}

class FakeProviderUsageHttpClient implements ProviderUsageHttpClient {
  FakeProviderUsageHttpClient({this.response, this.error});

  final ProviderUsageHttpResponse? response;
  final Object? error;
  final requests = <ProviderUsageHttpRequest>[];

  @override
  Future<ProviderUsageHttpResponse> send(
    ProviderUsageHttpRequest request,
  ) async {
    requests.add(request);
    if (error != null) throw error!;
    return response!;
  }
}

class FakeCredentialScope implements ProviderCredentialScope {
  const FakeCredentialScope(this.values);

  final Map<String, String> values;

  @override
  Iterable<String> get fields => values.keys;

  @override
  bool get isEmpty => values.isEmpty;

  @override
  String? valueFor(String field) => values[field];
}

class FakeCredentialResolver implements ProviderCredentialResolver {
  const FakeCredentialResolver(this.scope);

  final ProviderCredentialScope? scope;

  @override
  Future<ProviderCredentialScope?> resolve(ManagedProvider provider) async =>
      scope;
}
