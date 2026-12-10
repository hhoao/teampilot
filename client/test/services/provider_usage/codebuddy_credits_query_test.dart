import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../support/in_memory_filesystem.dart';
import 'managed_provider_query_support.dart';

ManagedProvider _provider() => ManagedProvider(
  id: 'm1',
  name: 'CodeBuddy',
  kind: ManagedProviderKind.apiBalance,
  queryId: 'codebuddy-credits',
  credentialSource: const ManagedProviderCliLogin(
    cli: AgentId('codebuddy'),
    rowId: 'codebuddy-mp-m1',
  ),
  endpointConfig: ManagedProviderEndpointConfig(
    url: 'https://www.codebuddy.cn/billing/meter/get-user-resource-summary',
    method: 'POST',
    credentialField: 'accessToken',
    credentialName: 'Authorization',
    credentialPrefix: 'Bearer ',
  ),
);

class _FakeHttp implements ProviderUsageHttpClient {
  _FakeHttp({this.response});

  final ProviderUsageHttpResponse? response;
  final requests = <ProviderUsageHttpRequest>[];

  @override
  Future<ProviderUsageHttpResponse> send(
    ProviderUsageHttpRequest request,
  ) async {
    requests.add(request);
    return response!;
  }
}

void main() {
  late InMemoryFilesystem fs;
  final now = DateTime.fromMillisecondsSinceEpoch(1_700_000_000_000);
  final expiresAt = DateTime.now()
      .add(const Duration(days: 30))
      .millisecondsSinceEpoch;

  final capability = AgentCatalog.instance
      .capabilitiesOf<ManagedProviderUsageCapability>(const AgentId('codebuddy'))
      .single;
  final query = capability.queries.singleWhere(
    (query) => query.id == 'codebuddy-credits',
  );

  setUp(() {
    fs = InMemoryFilesystem();
  });

  Future<void> writeAuth({
    String accessToken = 'cb-token',
    String domain = 'www.codebuddy.cn',
    int? expires,
  }) => fs.writeString(
    '/tp/providers/codebuddy/codebuddy-mp-m1.auth.json',
    jsonEncode({
      'accessToken': accessToken,
      'expiresAt': expires ?? expiresAt,
      'domain': domain,
    }),
  );

  Future<ProviderUsageSnapshot> fetch(
    ProviderUsageHttpClient http, {
    ProviderCredentialScope? scope = const FakeCredentialScope({
      'accessToken': 'cb-token',
      'domain': 'www.codebuddy.cn',
    }),
  }) => query.fetch(
    _provider(),
    ManagedProviderQueryContext(
      fs: fs,
      basePath: '/tp',
      credentials: FakeCredentialResolver(scope),
      http: http,
      now: now,
    ),
  );

  test('maps total credits from the resolved login', () async {
    final http = _FakeHttp(
      response: const ProviderUsageHttpResponse(
        statusCode: 200,
        body:
            '{"code":0,"msg":"OK","data":{"TotalCredits":"2476.53000001","CreditGroups":[]}}',
      ),
    );

    final snapshot = await fetch(http);

    expect(snapshot.status, ProviderUsageStatus.ready);
    expect(snapshot.measures.single.remaining, '2476.53000001');
    expect(snapshot.measures.single.unit, 'credits');
    expect(snapshot.measures.single.kind, ProviderUsageMeasureKind.balance);
    final request = http.requests.single;
    expect(request.method, 'POST');
    expect(
      request.uri.toString(),
      'https://www.codebuddy.cn/billing/meter/get-user-resource-summary',
    );
    expect(request.headers['authorization'], 'Bearer cb-token');
    expect(request.body, '{}');
  });

  test('uses the account realm from the credential scope', () async {
    final http = _FakeHttp(
      response: const ProviderUsageHttpResponse(
        statusCode: 200,
        body: '{"code":0,"data":{"TotalCredits":"10"}}',
      ),
    );

    await fetch(
      http,
      scope: const FakeCredentialScope({
        'accessToken': 'cb-token',
        'domain': 'www.codebuddy.ai',
      }),
    );

    expect(
      http.requests.single.uri.toString(),
      'https://www.codebuddy.ai/billing/meter/get-user-resource-summary',
    );
  });

  test('missing scope fails with missingCredential', () async {
    await expectLater(
      fetch(_FakeHttp(), scope: null),
      throwsA(
        isA<ManagedProviderUsageQueryError>().having(
          (error) => error.code,
          'code',
          ManagedProviderUsageQueryErrorCode.missingCredential,
        ),
      ),
    );
  });

  test('untrusted realm fails closed with unsupported', () async {
    await expectLater(
      fetch(
        _FakeHttp(),
        scope: const FakeCredentialScope({
          'accessToken': 'cb-token',
          'domain': 'evil.example',
        }),
      ),
      throwsA(
        isA<ManagedProviderUsageQueryError>().having(
          (error) => error.code,
          'code',
          ManagedProviderUsageQueryErrorCode.unsupported,
        ),
      ),
    );
  });

  test('rejected token maps to authenticationFailed', () async {
    await expectLater(
      fetch(
        _FakeHttp(
          response: const ProviderUsageHttpResponse(
            statusCode: 401,
            body: '{}',
          ),
        ),
      ),
      throwsA(
        isA<ManagedProviderUsageQueryError>().having(
          (error) => error.code,
          'code',
          ManagedProviderUsageQueryErrorCode.authenticationFailed,
        ),
      ),
    );
  });

  test('malformed summary maps to responseParseFailed', () async {
    await expectLater(
      fetch(
        _FakeHttp(
          response: const ProviderUsageHttpResponse(
            statusCode: 200,
            body: '{"code":0,"data":{}}',
          ),
        ),
      ),
      throwsA(
        isA<ManagedProviderUsageQueryError>().having(
          (error) => error.code,
          'code',
          ManagedProviderUsageQueryErrorCode.responseParseFailed,
        ),
      ),
    );
  });

  group('CodebuddyCliCredentialReader', () {
    const row = AppProviderConfig(
      id: 'codebuddy-mp-m1',
      cli: AgentId('codebuddy'),
      name: 'CodeBuddy',
    );

    Future<ProviderCredentialScope?> read() => capability.credentialReader!.read(
      fs: fs,
      basePath: '/tp',
      row: row,
    );

    test('reads the per-row login document', () async {
      await writeAuth();

      final scope = await read();

      expect(scope, isNotNull);
      expect(scope!.valueFor('accessToken'), 'cb-token');
      expect(scope.valueFor('domain'), 'www.codebuddy.cn');
    });

    test('missing login resolves to null', () async {
      expect(await read(), isNull);
    });

    test('expired login resolves to null', () async {
      await writeAuth(
        expires: now
            .subtract(const Duration(minutes: 5))
            .millisecondsSinceEpoch,
      );

      expect(await read(), isNull);
    });
  });
}
