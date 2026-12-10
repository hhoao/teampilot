import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_antigravity/teampilot_agent_antigravity.dart';
import 'package:teampilot_common/agent_id.dart';

import 'support/in_memory_filesystem.dart';

void main() {
  final now = DateTime.fromMillisecondsSinceEpoch(1_700_000_000_000);

  ManagedProviderQueryContext context({
    ProviderCredentialScope? scope = const FakeCredentialScope({
      'accessToken': 'ya29.token',
    }),
    required ProviderUsageHttpClient http,
  }) => ManagedProviderQueryContext(
    fs: InMemoryFilesystem(),
    basePath: '/base',
    credentials: FakeCredentialResolver(scope),
    http: http,
    now: now,
  );

  test('capability binds the antigravity preset to the official row', () {
    const capability = AntigravityManagedProviderUsageCapability();
    final preset = capability.presets.single;

    expect(preset.id, 'antigravity');
    expect(preset.appProviderPresetIds, ['antigravity']);
    expect(preset.template.queryId, antigravityQuotaQueryId);
    expect(preset.template.credentialSource, isA<ManagedProviderCliLogin>());
    expect(
      (preset.template.credentialSource as ManagedProviderCliLogin).cli,
      const AgentId('antigravity'),
    );
    expect(capability.queries.single.id, antigravityQuotaQueryId);
    expect(capability.credentialReader, isNotNull);
  });

  test('provider capability owns dedicated rows but no shared row', () {
    const capability = AntigravityProviderCapability();

    expect(capability.sharedRowId, isNull);
    final row = capability.rowTemplate(
      managedProviderId: 'antigravity-mp-1',
      managedProviderName: 'Mine',
    );
    expect(row.id, 'antigravity-mp-1');
    expect(row.cli, const AgentId('antigravity'));
    expect(row.isOfficial, isTrue);
    expect(row.name, 'Google account (Mine)');
  });

  group('credential reader', () {
    final reader = const AntigravityCliCredentialReader();
    const row = AppProviderConfig(
      id: 'antigravity',
      cli: AgentId('antigravity'),
      name: 'Google account',
      isOfficial: true,
    );
    final tokenPath =
        '/base/cli-login/antigravity/antigravity/home/.gemini/'
        'antigravity-acp/acp_token.json';

    test('reads the nested adapter token', () async {
      final fs = InMemoryFilesystem();
      fs.files[tokenPath] = jsonEncode({
        'token': {'access_token': 'ya29.nested', 'token_type': 'Bearer'},
        'auth_method': 'consumer',
      });

      final scope = await reader.read(
        fs: fs,
        basePath: '/base',
        row: row,
      );

      expect(scope?.valueFor('accessToken'), 'ya29.nested');
    });

    test('accepts a flat token file', () async {
      final fs = InMemoryFilesystem();
      fs.files[tokenPath] = jsonEncode({'access_token': 'ya29.flat'});

      final scope = await reader.read(
        fs: fs,
        basePath: '/base',
        row: row,
      );

      expect(scope?.valueFor('accessToken'), 'ya29.flat');
    });

    test('returns null when the row never signed in', () async {
      final scope = await reader.read(
        fs: InMemoryFilesystem(),
        basePath: '/base',
        row: row,
      );

      expect(scope, isNull);
    });
  });

  group('quota query', () {
    test('maps every group bucket to a used-percent measure', () async {
      final http = _FakeHttp({
        'loadCodeAssist': () => _json({
          'cloudaicompanionProject': 'project-1',
          'currentTier': {'id': 'standard'},
        }),
        'retrieveUserQuotaSummary': () => _json({
          'groups': [
            {
              'displayName': 'Gemini Models',
              'buckets': [
                {
                  'window': 'WEEKLY',
                  'remainingFraction': 0.075,
                  'resetTime': '2026-10-25T00:00:00Z',
                },
                {'window': '5-HOUR', 'remainingFraction': 0.419},
              ],
            },
            {
              'displayName': 'Claude and GPT models',
              'buckets': [
                {
                  'window': 'WEEKLY',
                  'remainingFraction': 0.252,
                  'resetTime': '2026-10-26T00:00:00Z',
                },
                {'window': '5-HOUR', 'remainingFraction': 1},
              ],
            },
          ],
        }),
      });

      final snapshot = await const AntigravityQuotaQuery().fetch(
        _entry,
        context(http: http),
      );

      expect(snapshot.status, ProviderUsageStatus.ready);
      expect(snapshot.fetchedAt, now.millisecondsSinceEpoch);
      expect(snapshot.measures.map((measure) => measure.label), [
        'Gemini Weekly',
        'Gemini 5h',
        'Claude/GPT Weekly',
        'Claude/GPT 5h',
      ]);
      expect(snapshot.measures.map((measure) => measure.used), [
        '92.5',
        '58.1',
        '74.8',
        '0',
      ]);
      expect(snapshot.measures.map((measure) => measure.remaining), [
        '7.5',
        '41.9',
        '25.2',
        '100',
      ]);
      expect(
        snapshot.measures.first.resetsAt,
        DateTime.utc(2026, 10, 25).millisecondsSinceEpoch,
      );
      expect(
        snapshot.measures.map((measure) => measure.unit).toSet(),
        {'%'},
      );
      expect(http.requests.first.body, contains('ANTIGRAVITY'));
      expect(http.requests.last.body, contains('project-1'));
      expect(
        http.requests.first.headers['Authorization'],
        'Bearer ya29.token',
      );
    });

    test('skips disabled buckets and asks without a project', () async {
      final http = _FakeHttp({
        'loadCodeAssist': () => const ProviderUsageHttpResponse(
          statusCode: 403,
          body: '{"error":{"message":"no license"}}',
        ),
        'retrieveUserQuotaSummary': () => _json({
          'groups': [
            {
              'displayName': 'Gemini',
              'buckets': [
                {'window': 'WEEKLY', 'remainingFraction': 1, 'disabled': true},
                {'window': 'WEEKLY', 'remainingFraction': 0.5},
              ],
            },
          ],
        }),
      });

      final snapshot = await const AntigravityQuotaQuery().fetch(
        _entry,
        context(http: http),
      );

      expect(snapshot.measures.single.label, 'Gemini Weekly');
      expect(snapshot.measures.single.used, '50');
      expect(http.requests.last.body, '{}');
    });

    test('surfaces an authentication failure', () async {
      final http = _FakeHttp({
        'loadCodeAssist': () => _json({'cloudaicompanionProject': 'p'}),
        'retrieveUserQuotaSummary': () => const ProviderUsageHttpResponse(
          statusCode: 401,
          body: '',
        ),
      });

      await expectLater(
        const AntigravityQuotaQuery().fetch(_entry, context(http: http)),
        throwsA(
          isA<ManagedProviderUsageQueryError>().having(
            (error) => error.code,
            'code',
            ManagedProviderUsageQueryErrorCode.authenticationFailed,
          ),
        ),
      );
    });

    test('fails when no bucket carries a fraction', () async {
      final http = _FakeHttp({
        'loadCodeAssist': () => _json({'cloudaicompanionProject': 'p'}),
        'retrieveUserQuotaSummary': () => _json({'groups': []}),
      });

      await expectLater(
        const AntigravityQuotaQuery().fetch(_entry, context(http: http)),
        throwsA(
          isA<ManagedProviderUsageQueryError>().having(
            (error) => error.code,
            'code',
            ManagedProviderUsageQueryErrorCode.responseParseFailed,
          ),
        ),
      );
    });

    test('fails without a credential', () async {
      final http = _FakeHttp({});

      await expectLater(
        const AntigravityQuotaQuery().fetch(
          _entry,
          context(scope: null, http: http),
        ),
        throwsA(
          isA<ManagedProviderUsageQueryError>().having(
            (error) => error.code,
            'code',
            ManagedProviderUsageQueryErrorCode.missingCredential,
          ),
        ),
      );
    });
  });
}

final _entry = const AntigravityManagedProviderUsageCapability()
    .presets
    .single
    .template
    .copyWith(id: 'antigravity-1', name: 'Antigravity');

ProviderUsageHttpResponse _json(Map<String, Object?> body) =>
    ProviderUsageHttpResponse(statusCode: 200, body: jsonEncode(body));

class _FakeHttp implements ProviderUsageHttpClient {
  _FakeHttp(this._routes);

  final Map<String, ProviderUsageHttpResponse Function()> _routes;
  final List<ProviderUsageHttpRequest> requests = [];

  @override
  Future<ProviderUsageHttpResponse> send(ProviderUsageHttpRequest request) async {
    requests.add(request);
    for (final entry in _routes.entries) {
      if (request.uri.path.contains(entry.key)) return entry.value();
    }
    throw StateError('unexpected request ${request.uri}');
  }
}

class FakeCredentialScope implements ProviderCredentialScope {
  const FakeCredentialScope(this._values);

  final Map<String, String> _values;

  @override
  bool get isEmpty => _values.isEmpty;

  @override
  Iterable<String> get fields => _values.keys;

  @override
  String? valueFor(String field) => _values[field];
}

class FakeCredentialResolver implements ProviderCredentialResolver {
  const FakeCredentialResolver(this._scope);

  final ProviderCredentialScope? _scope;

  @override
  Future<ProviderCredentialScope?> resolve(ManagedProvider provider) async =>
      _scope;
}
