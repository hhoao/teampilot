import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_contracts/src/apply_ports.dart';
import 'package:teampilot_agent_contracts/src/provider/credential_contracts.dart';
import 'package:teampilot_agent_contracts/src/provider/provider_config.dart';
import 'package:teampilot_agent_contracts/src/provider/provider_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  group('typed provider config', () {
    test('all value kinds round-trip through a JSON boundary', () {
      final values = <ProviderConfigValue>[
        const ProviderConfigNull(),
        const ProviderConfigBoolean(true),
        const ProviderConfigInteger(42),
        ProviderConfigNumber(1.25),
        const ProviderConfigText('value'),
        ProviderConfigList(const [
          ProviderConfigInteger(1),
          ProviderConfigText('nested'),
        ]),
        ProviderConfigFields(const [
          ProviderConfigEntry(
            key: 'enabled',
            value: ProviderConfigBoolean(true),
          ),
          ProviderConfigEntry(key: 'retries', value: ProviderConfigInteger(3)),
        ]),
      ];

      for (final value in values) {
        final encoded = jsonEncode(ProviderConfigCodec.encodeValue(value));
        expect(
          ProviderConfigCodec.decodeValue(jsonDecode(encoded)),
          value,
          reason: value.runtimeType.toString(),
        );
      }
    });

    test('provider and config codecs round-trip typed descriptors', () {
      const codec = _TestProviderConfigCodec();
      final provider = ProviderDescriptor(
        agentId: const AgentId('codex'),
        id: 'custom',
        name: 'Custom provider',
        config: ProviderConfigFields([
          ProviderConfigEntry(
            key: 'headers',
            value: ProviderConfigFields(const [
              ProviderConfigEntry(
                key: 'x-client',
                value: ProviderConfigText('teampilot'),
              ),
            ]),
          ),
          ProviderConfigEntry(
            key: 'models',
            value: ProviderConfigList(const [
              ProviderConfigText('model-a'),
              ProviderConfigText('model-b'),
            ]),
          ),
        ]),
        credential: const CredentialReference(
          id: 'credential-ref',
          kind: 'oauth',
        ),
        defaultModelId: 'model-a',
      );

      final encoded =
          jsonDecode(jsonEncode(codec.encodeProvider(provider)))
              as Map<String, Object?>;
      final decoded = codec.decodeProvider(encoded);

      expect(decoded, provider);
      expect(
        codec.decodeConfig(codec.encodeConfig(provider.config)),
        provider.config,
      );
      expect(encoded['credential'], {'id': 'credential-ref', 'kind': 'oauth'});
      expect(encoded.containsKey('accessToken'), isFalse);
    });

    test('encoding is deterministic and preserves declared field order', () {
      final fields = ProviderConfigFields([
        ProviderConfigEntry(key: 'zeta', value: const ProviderConfigInteger(2)),
        ProviderConfigEntry(
          key: 'alpha',
          value: const ProviderConfigInteger(1),
        ),
      ]);

      final first = ProviderConfigCodec.encodeValue(fields);
      final second = ProviderConfigCodec.encodeValue(fields);
      final entries = (first as Map<String, Object?>)['entries'] as List;

      expect(first, second);
      expect(entries.map((entry) => (entry as Map)['key']), ['zeta', 'alpha']);
    });

    test('codec rejects unknown, missing, and inconsistent value types', () {
      final invalid = <Object?>[
        null,
        true,
        1,
        1.5,
        'text',
        <Object?>[],
        <String, Object?>{},
        {'type': 'unknown'},
        {'type': 'null', 'value': null},
        {'type': 'boolean', 'value': 1},
        {'type': 'integer', 'value': 1.0},
        {'type': 'number', 'value': 1},
        {'type': 'number', 'value': double.nan},
        {'type': 'text', 'value': 1},
        {
          'type': 'list',
          'items': <Object?>[{}],
        },
        {
          'type': 'fields',
          'entries': <Object?>[{}],
        },
        {'type': 'text', 'value': 'ok', 'extra': true},
      ];

      for (final value in invalid) {
        expect(
          () => ProviderConfigCodec.decodeValue(value),
          throwsFormatException,
          reason: value.toString(),
        );
      }
      expect(() => ProviderConfigNumber(double.infinity), throwsArgumentError);
    });

    test('field codec rejects malformed and duplicate entries', () {
      const codec = _TestProviderConfigCodec();
      final duplicate = <Object?>[
        {
          'key': 'same',
          'value': {'type': 'integer', 'value': 1},
        },
        {
          'key': 'same',
          'value': {'type': 'integer', 'value': 2},
        },
      ];
      final malformed = <Map<String, Object?>>[
        {
          'entries': <Object?>[
            {'key': 'missing-value'},
          ],
        },
        {
          'entries': <Object?>[
            {
              'key': 1,
              'value': {'type': 'null'},
            },
          ],
        },
        {
          'entries': <Object?>[
            {
              'key': 'extra',
              'value': {'type': 'null'},
              'x': 1,
            },
          ],
        },
        {'entries': <Object?>{}},
        {'entries': <Object?>[], 'unknown': true},
      ];

      expect(
        () => ProviderConfigFields([
          ProviderConfigEntry(key: 'same', value: const ProviderConfigNull()),
          ProviderConfigEntry(key: 'same', value: const ProviderConfigNull()),
        ]),
        throwsArgumentError,
      );
      expect(
        () => ProviderConfigCodec.decodeValue({
          'type': 'fields',
          'entries': duplicate,
        }),
        throwsFormatException,
      );
      for (final json in malformed) {
        expect(() => codec.decodeConfig(json), throwsFormatException);
      }
    });

    test('provider codec rejects malformed descriptors', () {
      const codec = _TestProviderConfigCodec();
      final valid = codec.encodeProvider(_provider());
      final invalid = <Map<String, Object?>>[
        {...valid, 'unknown': true},
        {...valid, 'agentId': 'Invalid Id'},
        {...valid, 'config': <Object?>[]},
        {...valid, 'credential': <Object?>[]},
        {...valid, 'defaultModelId': 1},
      ];

      for (final json in invalid) {
        expect(() => codec.decodeProvider(json), throwsFormatException);
      }
    });
  });

  group('immutable values', () {
    test('collections are defensive copies and cannot be mutated', () {
      final listValues = <ProviderConfigValue>[const ProviderConfigNull()];
      final list = ProviderConfigList(listValues);
      listValues.add(const ProviderConfigInteger(2));
      expect(list.values, hasLength(1));
      expect(
        () => list.values.add(const ProviderConfigNull()),
        throwsUnsupportedError,
      );

      final entries = <ProviderConfigEntry>[
        ProviderConfigEntry(key: 'a', value: const ProviderConfigNull()),
      ];
      final fields = ProviderConfigFields(entries);
      entries.add(
        ProviderConfigEntry(key: 'b', value: const ProviderConfigNull()),
      );
      expect(fields.entries, hasLength(1));
      expect(() => fields.entries.clear(), throwsUnsupportedError);

      final providers = <ProviderDescriptor>[_provider()];
      final sources = <String>['native'];
      final snapshot = ProviderCatalogSnapshot(
        providers: providers,
        sources: sources,
      );
      providers.clear();
      sources.clear();
      expect(snapshot.providers, hasLength(1));
      expect(snapshot.sources, ['native']);
      expect(() => snapshot.providers.clear(), throwsUnsupportedError);
    });

    test('request and credential collections are immutable', () {
      final environment = <String, String>{'HOME': '/home/test'};
      final request = ProviderCatalogRequest(
        fs: _FileSystem(),
        homeDirectory: '/home/test',
        cwd: '/work',
        environment: environment,
      );
      environment['HOME'] = '/changed';
      expect(request.environment, {'HOME': '/home/test'});
      expect(() => request.environment.clear(), throwsUnsupportedError);

      final scopes = <String>['models.read'];
      final leaseRequest = CredentialLeaseRequest(
        reference: const CredentialReference(id: 'ref', kind: 'oauth'),
        sessionId: 'session-1',
        scopes: scopes,
      );
      final authRequest = AuthRequest(
        reference: leaseRequest.reference,
        scopes: scopes,
      );
      final refreshRequest = AuthRefreshRequest(
        reference: leaseRequest.reference,
        scopes: scopes,
      );
      scopes.add('models.write');
      for (final value in [
        leaseRequest.scopes,
        authRequest.scopes,
        refreshRequest.scopes,
      ]) {
        expect(value, ['models.read']);
        expect(() => value.clear(), throwsUnsupportedError);
      }
    });
  });

  group('capabilities and availability', () {
    test('every narrow interface matches its kernel capability key', () {
      const codec = _TestProviderConfigCodec();
      final catalog = _CatalogSource();
      final models = _ModelCatalog();
      final persistence = _Persistence();
      final credential = _CredentialCapability();
      final auth = _AuthFlow();
      final leases = _LeaseProvider();
      final cases = <(CapabilityKey<AgentCapability>, AgentCapability)>[
        (const CapabilityKey<ProviderConfigCodec>(), codec),
        (const CapabilityKey<ProviderCatalogSource>(), catalog),
        (const CapabilityKey<ModelCatalog>(), models),
        (const CapabilityKey<ProviderPersistence>(), persistence),
        (const CapabilityKey<CredentialCapability>(), credential),
        (const CapabilityKey<AuthFlow>(), auth),
        (const CapabilityKey<CredentialLeaseProvider>(), leases),
      ];
      final capabilities = cases.map((entry) => entry.$2).toList();

      for (final (key, expected) in cases) {
        expect(capabilities.where(key.matches), [same(expected)]);
      }
      expect(const CapabilityKey<AgentCapability>().matches(codec), isTrue);
    });

    test('callers distinguish missing, empty, and unsupported results', () {
      ProviderCatalogSource? optionalSource;
      expect(optionalSource, isNull);

      final empty = ProviderCatalogSnapshot();
      final unsupported = ProviderCatalogSnapshot(
        availability: CapabilityAvailability.unsupported,
      );
      final missingConfiguration = ProviderCatalogSnapshot(
        availability: CapabilityAvailability.missingConfiguration,
      );
      expect(empty.availability, CapabilityAvailability.available);
      expect(empty.providers, isEmpty);
      expect(unsupported.availability, CapabilityAvailability.unsupported);
      expect(
        missingConfiguration.availability,
        CapabilityAvailability.missingConfiguration,
      );
      expect(
        const CredentialProbe(health: CredentialHealth.missing).availability,
        CapabilityAvailability.available,
      );
      expect(
        const CredentialProbe(
          health: CredentialHealth.missing,
          availability: CapabilityAvailability.missingConfiguration,
        ).availability,
        CapabilityAvailability.missingConfiguration,
      );
    });
  });

  group('credential boundary', () {
    test('lease usability checks token and exact expiry', () {
      final now = DateTime.utc(2026, 11, 26, 12);
      final lease = CredentialLease(
        accessToken: 'short-lived-token',
        expiresAt: now.add(const Duration(minutes: 1)),
        epoch: 3,
        scopes: const ['models.read'],
      );

      expect(lease.isUsable(now), isTrue);
      expect(lease.isUsable(lease.expiresAt), isFalse);
      expect(
        lease.isUsable(lease.expiresAt.add(const Duration(seconds: 1))),
        isFalse,
      );
      expect(
        CredentialLease(
          accessToken: '',
          expiresAt: lease.expiresAt,
          epoch: 3,
        ).isUsable(now),
        isFalse,
      );
    });

    test('lease is redacted and has no Equatable or JSON API', () {
      const token = 'super-secret-access-token';
      final lease = CredentialLease(
        accessToken: token,
        expiresAt: DateTime.utc(2026, 11, 26, 13),
        epoch: 7,
      );

      expect(lease.toString(), isNot(contains(token)));
      expect(lease.toString(), contains('accessToken: <redacted>'));
      expect(lease, isNot(isA<Equatable>()));
      expect(() => (lease as dynamic).toJson(), throwsNoSuchMethodError);
      expect(
        const CredentialUnavailableException(
          CredentialHealth.rejected,
        ).toString(),
        isNot(contains(token)),
      );
    });

    test('references and auth results contain no refresh token', () {
      const reference = CredentialReference(id: 'opaque-ref', kind: 'oauth');
      final lease = CredentialLease(
        accessToken: 'lease-token',
        expiresAt: DateTime.utc(2026, 11, 26, 13),
        epoch: 1,
      );
      final challenge = AuthChallenge(
        kind: 'authorizationCode',
        instructions: 'Open the verification URL',
        verificationUri: Uri.parse('https://example.test/auth'),
        userCode: 'user-code',
      );

      expect(reference.props, ['opaque-ref', 'oauth']);
      expect(reference.toString(), isNot(contains('lease-token')));
      expect(AuthResult.success(lease).lease, same(lease));
      expect(AuthResult.challenge(challenge).challenge, same(challenge));
      final unavailable = AuthResult.unavailable(
        health: CredentialHealth.missing,
        availability: CapabilityAvailability.missingConfiguration,
      );
      expect(unavailable.lease, isNull);
      expect(unavailable.challenge, isNull);
      expect(
        unavailable.availability,
        CapabilityAvailability.missingConfiguration,
      );
    });
  });
}

ProviderDescriptor _provider() => ProviderDescriptor(
  agentId: const AgentId('codex'),
  id: 'custom',
  name: 'Custom',
  config: ProviderConfigFields([
    ProviderConfigEntry(
      key: 'enabled',
      value: const ProviderConfigBoolean(true),
    ),
  ]),
);

final class _TestProviderConfigCodec implements ProviderConfigCodec {
  const _TestProviderConfigCodec();

  @override
  ProviderDescriptor decodeProvider(Map<String, Object?> json) {
    _expectKeys(
      json,
      {'agentId', 'id', 'name', 'config'},
      {'credential', 'defaultModelId'},
    );
    final rawCredential = json['credential'];
    CredentialReference? credential;
    if (rawCredential != null) {
      final value = _object(rawCredential);
      _expectKeys(value, {'id', 'kind'});
      credential = CredentialReference(
        id: _text(value, 'id'),
        kind: _text(value, 'kind'),
      );
    }
    final defaultModel = json['defaultModelId'];
    return ProviderDescriptor(
      agentId: AgentId.fromJson(json['agentId']),
      id: _text(json, 'id'),
      name: _text(json, 'name'),
      config: decodeConfig(_object(json['config'])),
      credential: credential,
      defaultModelId: defaultModel == null
          ? null
          : _text(json, 'defaultModelId'),
    );
  }

  @override
  Map<String, Object?> encodeProvider(ProviderDescriptor provider) => {
    'agentId': provider.agentId.value,
    'id': provider.id,
    'name': provider.name,
    'config': encodeConfig(provider.config),
    if (provider.credential != null)
      'credential': {
        'id': provider.credential!.id,
        'kind': provider.credential!.kind,
      },
    if (provider.defaultModelId != null)
      'defaultModelId': provider.defaultModelId,
  };

  @override
  ProviderConfigFields decodeConfig(Map<String, Object?> json) {
    _expectKeys(json, {'entries'});
    final raw = json['entries'];
    if (raw is! List) throw const FormatException('entries must be a list');
    return ProviderConfigFields([for (final item in raw) _entry(item)]);
  }

  @override
  Map<String, Object?> encodeConfig(ProviderConfigFields config) => {
    'entries': [
      for (final entry in config.entries)
        {
          'key': entry.key,
          'value': ProviderConfigCodec.encodeValue(entry.value),
        },
    ],
  };

  ProviderConfigEntry _entry(Object? raw) {
    final json = _object(raw);
    _expectKeys(json, {'key', 'value'});
    return ProviderConfigEntry(
      key: _text(json, 'key'),
      value: ProviderConfigCodec.decodeValue(json['value']),
    );
  }
}

final class _CatalogSource implements ProviderCatalogSource {
  const _CatalogSource();

  @override
  Future<ProviderCatalogSnapshot> load(ProviderCatalogRequest request) async =>
      throw UnimplementedError();
}

final class _ModelCatalog implements ModelCatalog {
  const _ModelCatalog();

  @override
  Future<List<ModelDescriptor>> models(ProviderDescriptor provider) async =>
      throw UnimplementedError();
}

final class _Persistence implements ProviderPersistence {
  @override
  Future<List<ProviderDescriptor>> load(
    ProviderPersistenceContext context,
  ) async => throw UnimplementedError();

  @override
  Future<void> save(
    ProviderPersistenceContext context,
    List<ProviderDescriptor> providers,
  ) async => throw UnimplementedError();
}

final class _CredentialCapability implements CredentialCapability {
  @override
  Future<CredentialProbe> probe(CredentialReference reference) async =>
      throw UnimplementedError();

  @override
  List<CredentialAction> actionsFor(CredentialReference reference) =>
      throw UnimplementedError();
}

final class _AuthFlow implements AuthFlow {
  @override
  Future<AuthResult> authenticate(AuthRequest request) async =>
      throw UnimplementedError();

  @override
  Future<AuthResult> refresh(AuthRefreshRequest request) async =>
      throw UnimplementedError();
}

final class _LeaseProvider implements CredentialLeaseProvider {
  @override
  Future<CredentialLease> lease(CredentialLeaseRequest request) async =>
      throw UnimplementedError();
}

final class _FileSystem implements AgentWritableFileSystem {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

Map<String, Object?> _object(Object? value) {
  if (value is! Map<String, Object?>) {
    throw const FormatException('Expected object');
  }
  return value;
}

String _text(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! String || value.isEmpty) throw FormatException('Expected $key');
  return value;
}

void _expectKeys(
  Map<String, Object?> json,
  Set<String> required, [
  Set<String> optional = const {},
]) {
  final allowed = {...required, ...optional};
  if (!required.every(json.containsKey) || !json.keys.every(allowed.contains)) {
    throw const FormatException('Missing or unknown key');
  }
}
