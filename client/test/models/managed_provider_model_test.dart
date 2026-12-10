import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

const _ownSecret = ManagedProviderOwnSecret(secretRef: 'managed-provider:p1');

void main() {
  test('ManagedProvider round-trips without a CLI field', () {
    final p = ManagedProvider(
      id: 'p1',
      name: 'Example',
      kind: ManagedProviderKind.apiBalance,
      queryId: httpJsonMappingQueryId,
      credentialSource: _ownSecret,
    );

    final json = p.toJson();

    expect(json.containsKey('cli'), isFalse);
    expect(ManagedProvider.fromJson(json), p);
  });

  test('preserves unknown fields across a round trip', () {
    final provider = ManagedProvider.fromJson({
      'id': 'p1',
      'name': 'Example',
      'kind': 'subscriptionQuota',
      'queryId': 'http-json',
      'credentialSource': _ownSecret.toJson(),
      'futureField': {'enabled': true},
    });

    final json = provider.toJson();

    expect(provider.unknownFields['futureField'], {'enabled': true});
    expect(json['futureField'], {'enabled': true});
    expect(json['queryId'], 'http-json');
  });

  test('unknown provider kind falls back to unknown', () {
    final provider = ManagedProvider.fromJson({
      'id': 'p1',
      'name': 'Example',
      'kind': 'futureKind',
      'queryId': 'adapter',
      'credentialSource': _ownSecret.toJson(),
    });

    expect(provider.kind, ManagedProviderKind.unknown);
    expect(provider.toJson()['kind'], 'unknown');
  });

  test('round-trips endpoint, brand, and display configuration', () {
    final provider = ManagedProvider(
      id: 'p1',
      name: 'Example',
      brand: ManagedProviderBrand(
        name: 'Example Cloud',
        iconUrl: 'https://example.test/icon.svg',
      ),
      websiteUrl: 'https://example.test',
      kind: ManagedProviderKind.customHttp,
      queryId: httpJsonMappingQueryId,
      endpointConfig: ManagedProviderEndpointConfig(
        url: 'https://example.test/usage',
        method: 'POST',
        responsePath: 'data.usage',
      ),
      displayConfig: ManagedProviderDisplayConfig(
        currency: 'USD',
        unit: 'credits',
        decimalPlaces: 2,
      ),
      credentialSource: _ownSecret,
    );

    expect(ManagedProvider.fromJson(provider.toJson()), provider);
  });

  test('round-trips safe HTTP request mapping without credential values', () {
    final provider = ManagedProvider(
      id: 'p1',
      name: 'Example',
      kind: ManagedProviderKind.customHttp,
      queryId: httpJsonMappingQueryId,
      endpointConfig: ManagedProviderEndpointConfig(
        url: 'https://example.test/usage?region=us',
        method: 'POST',
        responsePath: r'$.result',
        credentialField: 'apiKey',
        credentialName: 'X-API-Key',
        credentialPlacement: 'header',
        credentialPrefix: 'Bearer ',
        headers: {'X-Region': 'us', 'Authorization': 'Bearer header-secret'},
        body: {'scope': 'all', 'apiKey': 'body-secret'},
        windows: const [
          ManagedProviderUsageWindow(label: 'Usage', remaining: r'$.remaining'),
        ],
      ),
      credentialSource: _ownSecret,
    );

    final encoded = jsonEncode(provider.toJson());

    expect(ManagedProvider.fromJson(provider.toJson()), provider);
    expect(encoded, isNot(contains('header-secret')));
    expect(encoded, isNot(contains('body-secret')));
    expect((provider.toJson()['endpointConfig'] as Map)['headers'], {
      'X-Region': 'us',
    });
    expect((provider.toJson()['endpointConfig'] as Map)['body'], {
      'scope': 'all',
    });
  });

  test('deep-copies and freezes caller-provided provider collections', () {
    final windows = <ManagedProviderUsageWindow>[
      const ManagedProviderUsageWindow(
        label: 'Usage',
        remaining: r'$.remaining',
      ),
    ];
    final unknown = <String, Object?>{
      'safe': <String, Object?>{
        'items': <Object?>[1],
      },
    };
    final provider = ManagedProvider(
      id: 'p1',
      name: 'Example',
      kind: ManagedProviderKind.customHttp,
      queryId: httpJsonMappingQueryId,
      endpointConfig: ManagedProviderEndpointConfig(windows: windows),
      unknownFields: unknown,
      credentialSource: _ownSecret,
    );

    windows.add(
      const ManagedProviderUsageWindow(label: 'Other', remaining: r'$.other'),
    );
    (unknown['safe'] as Map<String, Object?>)['items'] = <Object?>[2];

    expect(provider.endpointConfig.windows.single.label, 'Usage');
    expect(provider.unknownFields['safe'], {
      'items': [1],
    });
    expect(
      () => provider.unknownFields['new'] = 'value',
      throwsUnsupportedError,
    );
  });

  test('copyWith deep-copies replacement collections', () {
    final unknown = <String, Object?>{
      'future': <String, Object?>{'enabled': true},
    };
    final provider = ManagedProvider(
      id: 'p1',
      name: 'Example',
      kind: ManagedProviderKind.apiBalance,
      queryId: 'adapter',
      credentialSource: _ownSecret,
    ).copyWith(unknownFields: unknown);

    (unknown['future'] as Map<String, Object?>)['enabled'] = false;

    expect(provider.unknownFields['future'], {'enabled': true});
  });

  test('preserves safe future body keys while avoiding a CLI field', () {
    final config = ManagedProviderEndpointConfig(
      body: {
        'token': 'data.token',
        'tokenCount': 'token',
        'apiKey': 'secret',
        'X-Api-Key': 'secret',
        'Authorization': 'Bearer secret',
        'X-Auth-Token': 'secret',
        'Bearer-Token': 'secret',
        'client secret': 'secret',
        'json': '{"apiKey":"secret"}',
        'nested': {
          'privateKey': 'secret',
          'credential': 'secret',
          'safe': 'data.safe',
        },
      },
    );
    final json = config.toJson();

    expect(json['body'], {
      'tokenCount': 'token',
      'nested': {'safe': 'data.safe'},
    });
  });

  test('redacts bearer credentials while preserving safe future values', () {
    final config = ManagedProviderEndpointConfig(
      body: {'safe': 'token', 'bearer': 'Bearer mapping-secret'},
    );
    final provider = ManagedProvider(
      id: 'p1',
      name: 'Example',
      kind: ManagedProviderKind.customHttp,
      queryId: 'adapter',
      endpointConfig: config,
      credentialSource: _ownSecret,
      unknownFields: {
        'futureCredential': 'Bearer provider-secret',
        'X-Api-Key': 'provider-secret',
        'X-Auth-Token': 'provider-secret',
        'Bearer-Token': 'provider-secret',
        'futureList': ['Bearer list-secret', 'safe'],
        'safeFuture': 'future value',
      },
    );

    final json = provider.toJson();
    final encoded = jsonEncode(json);

    expect(encoded, isNot(contains('mapping-secret')));
    expect(encoded, isNot(contains('provider-secret')));
    expect(encoded, isNot(contains('list-secret')));
    expect(json['safeFuture'], 'future value');
    expect(json.containsKey('futureCredential'), isFalse);
    expect(json['futureList'], [null, 'safe']);
    expect((config.body['safe']), 'token');
    expect(config.body.containsKey('bearer'), isFalse);
  });

  test('sanitizes endpoint URL credentials while preserving safe URLs', () {
    final unsafe = ManagedProvider(
      id: 'p1',
      name: 'Example',
      kind: ManagedProviderKind.customHttp,
      queryId: 'adapter',
      credentialSource: _ownSecret,
      endpointConfig: ManagedProviderEndpointConfig(
        url:
            'https://user:pass@example.test/usage?apiKey=query-secret&X-Api-Key=query-x-secret&X-Auth-Token=query-auth-secret&Bearer-Token=query-bearer-secret&tokenCount=2#clientSecret=fragment-secret',
      ),
    );
    final safe = ManagedProviderEndpointConfig(
      url: 'https://example.test/usage?region=us#overview',
    );
    final safeFragment = ManagedProviderEndpointConfig(
      url: 'https://example.test/usage?apiKey=query-secret#overview',
    );

    expect(
      unsafe.endpointConfig.url,
      'https://example.test/usage?tokenCount=2',
    );
    expect(
      (unsafe.toJson()['endpointConfig'] as Map)['url'],
      'https://example.test/usage?tokenCount=2',
    );
    expect(safe.url, 'https://example.test/usage?region=us#overview');
    expect(safeFragment.url, 'https://example.test/usage#overview');
    expect(
      ManagedProviderEndpointConfig.fromJson(
        Map<String, Object?>.from(unsafe.toJson()['endpointConfig'] as Map),
      ),
      unsafe.endpointConfig,
    );
    expect(unsafe.endpointConfig.hadUnsafeUrl, isTrue);
  });

  test('sanitizes known provider strings but preserves ordinary text', () {
    final provider = ManagedProvider(
      id: 'p1',
      name: 'Authorization: Bearer provider-secret',
      kind: ManagedProviderKind.customHttp,
      queryId: 'adapter',
      websiteUrl: 'https://user:pass@example.test',
      brand: ManagedProviderBrand(
        name: 'Bearer brand-secret',
        iconUrl: 'Authorization: Bearer icon-secret',
        iconColor: 'blue',
      ),
      credentialSource: _ownSecret,
    );

    final json = provider.toJson();
    final encoded = jsonEncode(json);

    expect(encoded, isNot(contains('provider-secret')));
    expect(encoded, isNot(contains('brand-secret')));
    expect(encoded, isNot(contains('icon-secret')));
    expect(json['websiteUrl'], 'https://example.test');
    expect((json['brand'] as Map)['name'], isEmpty);
    expect((json['brand'] as Map)['iconColor'], 'blue');
  });

  test('filters nested cli body keys', () {
    final config = ManagedProviderEndpointConfig(
      body: {
        'nested': {'cli': 'claude', 'safe': 'data.safe'},
      },
    );

    expect(config.toJson()['body'], {
      'nested': {'safe': 'data.safe'},
    });
  });

  test('round-trips credential source, template and windows', () {
    final provider = ManagedProvider(
      id: 'p1',
      name: 'Cursor',
      kind: ManagedProviderKind.subscriptionQuota,
      queryId: httpJsonMappingQueryId,
      credentialSource: const ManagedProviderCliLogin(
        cli: AgentId('cursor'),
        rowId: 'cursor-account',
      ),
      endpointConfig: ManagedProviderEndpointConfig(
        url: 'https://cursor.com/api/usage-summary',
        credentialName: 'Cookie',
        credentialTemplate:
            'WorkosCursorSessionToken={accountId}::{accessToken}',
        headers: {'Accept': 'application/json'},
        windows: const [
          ManagedProviderUsageWindow(
            label: 'Plan',
            used: r'$.individualUsage.plan.totalPercentUsed',
            unit: '%',
            resetsAt: r'$.billingCycleEnd',
          ),
        ],
      ),
    );

    expect(ManagedProvider.fromJson(provider.toJson()), provider);
    expect(provider.toJson()['credentialSource'], {
      'type': 'cliLogin',
      'cli': 'cursor',
      'rowId': 'cursor-account',
    });
  });

  test('round-trips every credential source variant', () {
    final sources = <ManagedProviderCredentialSource>[
      const ManagedProviderOwnSecret(secretRef: 's1', vaultEntryId: 'v1'),
      const ManagedProviderCliLogin(cli: AgentId('claude'), rowId: 'row-1'),
      const ManagedProviderLinkedProvider(
        cli: AgentId('claude'),
        providerId: 'deepseek',
      ),
    ];
    for (final source in sources) {
      final provider = ManagedProvider(
        id: 'p1',
        name: 'Example',
        kind: ManagedProviderKind.apiBalance,
        queryId: httpJsonMappingQueryId,
        credentialSource: source,
      );
      expect(ManagedProvider.fromJson(provider.toJson()).credentialSource, source);
    }
  });

  test('degrades malformed credential sources to an unconfigured secret', () {
    for (final raw in <Object?>[
      null,
      'cli:claude',
      {'type': 'cliLogin', 'cli': '', 'rowId': 'r'},
      {'type': 'linkedProvider', 'cli': 'claude'},
      {'type': 'unknownSource'},
    ]) {
      final provider = ManagedProvider.fromJson({
        'id': 'p1',
        'name': 'Example',
        'kind': 'apiBalance',
        'queryId': 'http-json',
        if (raw != null) 'credentialSource': raw,
      });
      expect(provider.credentialSource, isA<ManagedProviderOwnSecret>());
    }
  });

  test('uses safe defaults for malformed provider numeric JSON', () {
    for (final value in [double.nan, double.infinity, 1.5]) {
      final provider = ManagedProvider.fromJson({
        'id': 'p1',
        'name': 'Example',
        'kind': 'customHttp',
        'queryId': 'adapter',
        'credentialSource': _ownSecret.toJson(),
        'createdAt': value,
        'updatedAt': value,
        'displayConfig': {'decimalPlaces': value},
      });

      expect(provider.createdAt, 0);
      expect(provider.updatedAt, 0);
      expect(provider.displayConfig.decimalPlaces, isNull);
    }
  });
}
