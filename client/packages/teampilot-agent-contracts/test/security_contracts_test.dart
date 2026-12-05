import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  test('security capabilities retain kernel identity', () {
    const permission = _PermissionPolicy();
    const materializer = _SecretMaterializer();

    expect(permission, isA<AgentCapability>());
    expect(materializer, isA<AgentCapability>());
    expect(
      const CapabilityKey<LaunchPermissionPolicy>().matches(permission),
      isTrue,
    );
    expect(
      const CapabilityKey<SecretMaterializer>().matches(materializer),
      isTrue,
    );
  });

  test('permission queries use every protocol and transport pair', () {
    const policy = _PermissionPolicy();
    final queries = <(AgentProtocol, ExecutionTransport)>[];

    for (final protocol in AgentProtocol.values) {
      for (final transport in ExecutionTransport.values) {
        queries.add((protocol, transport));
        expect(policy.policiesFor(protocol, transport), {
          LaunchSecurityPolicy.fullAccess,
        });
        expect(policy.supportsUserConfiguration(protocol, transport), isTrue);
      }
    }
    expect(queries, hasLength(18));
  });

  test('security plan canonical metadata excludes secret material', () {
    const token = 'super-secret-access-token';
    final security = SecurityPlan(
      policy: LaunchSecurityPolicy.fullAccess,
      trust: TrustPolicy(enabled: true, directories: ['/workspace']),
      secrets: const [
        SecretRequirement(
          reference: CredentialReference(id: 'opaque-ref', kind: 'oauth'),
          destination: EnvironmentSecretDestination('API_TOKEN'),
          ttl: Duration(microseconds: 1501),
        ),
        SecretRequirement(
          reference: CredentialReference(id: 'file-ref', kind: 'oauth'),
          destination: FileSecretDestination('secrets/token.txt'),
          ttl: Duration(minutes: 5),
          mode: 256,
        ),
      ],
      network: NetworkPolicy(
        allowNetwork: false,
        allowedHosts: ['api.example.test'],
      ),
      workspace: WorkspaceAccessPolicy(
        allowWrites: false,
        directories: ['/workspace'],
      ),
    );

    final encoded = jsonEncode(security.toJson());
    final digest = PlanCanonicalCodec.digest(security.toJson());
    final secrets = security.toJson()['secrets'] as List<Object?>;

    expect(encoded, isNot(contains(token)));
    expect(digest, isNot(contains(token)));
    expect((secrets.first as Map<String, Object?>)['ttlMicroseconds'], 1501);
    expect(secrets.first, {
      'reference': {'id': 'opaque-ref', 'kind': 'oauth'},
      'destination': {'kind': 'environment', 'key': 'API_TOKEN'},
      'ttlMicroseconds': 1501,
      'mode': 384,
    });
    expect(
      PlanCanonicalCodec.digest(security.toJson()),
      digest,
      reason: 'identical metadata must have an identical digest',
    );
  });

  test('credential kind participates in security canonical metadata', () {
    SecurityPlan plan(String kind) => SecurityPlan(
      policy: LaunchSecurityPolicy.fullAccess,
      secrets: [
        SecretRequirement(
          reference: CredentialReference(id: 'same-ref', kind: kind),
          destination: const EnvironmentSecretDestination('TOKEN'),
          ttl: const Duration(minutes: 1),
        ),
      ],
    );

    final oauth = plan('oauth');
    final apiKey = plan('api-key');

    expect(oauth.toJson(), isNot(apiKey.toJson()));
    expect(
      PlanCanonicalCodec.digest(oauth.toJson()),
      isNot(PlanCanonicalCodec.digest(apiKey.toJson())),
    );
  });

  test(
    'secret file destinations reject escape and platform-specific paths',
    () {
      const safe = [
        'token.txt',
        'secrets/token.txt',
        r'secrets\token.txt',
        'nested/file-name.json',
      ];
      const unsafe = [
        '',
        '.',
        './token.txt',
        '../token.txt',
        'secrets/../token.txt',
        'secrets//token.txt',
        '/tmp/token.txt',
        r'\server\share\token.txt',
        r'C:\token.txt',
        'C:token.txt',
        'secrets/NUL.txt',
        'secrets/NUL .txt',
        'secrets/NUL ',
        'secrets/.. ',
        'secrets/token.',
        'secrets/token:stream',
        'secrets/\u0000token.txt',
      ];

      for (final path in safe) {
        expect(
          SecretRequirement.isSafeRelativePath(path),
          isTrue,
          reason: path,
        );
      }
      for (final path in unsafe) {
        expect(
          SecretRequirement.isSafeRelativePath(path),
          isFalse,
          reason: path,
        );
      }
    },
  );

  test('materialized secrets are immutable and redacted', () {
    final bytes = <int>[115, 101, 99, 114, 101, 116];
    final file = MaterializedSecretFile(
      relativePath: 'token.txt',
      bytes: bytes,
      mode: 384,
    );
    final environment = <String, String>{'API_TOKEN': 'super-secret-token'};
    final materialized = MaterializedSecurity(
      environment: environment,
      files: [file],
    );
    bytes.clear();
    environment.clear();

    expect(file.bytes, [115, 101, 99, 114, 101, 116]);
    expect(() => file.bytes.clear(), throwsUnsupportedError);
    expect(() => materialized.environment.clear(), throwsUnsupportedError);
    expect(() => materialized.files.clear(), throwsUnsupportedError);
    expect(file.toString(), isNot(contains('secret')));
    expect(materialized.toString(), isNot(contains('super-secret-token')));
    expect(materialized.toString(), contains('environmentKeys: API_TOKEN'));
    expect(materialized.toString(), isNot(contains('token.txt')));
  });

  test('authorization codes are redacted from request strings', () {
    final request = AuthRequest(
      reference: const CredentialReference(id: 'ref', kind: 'oauth'),
      authorizationCode: 'authorization-code-secret',
    );

    expect(request.toString(), isNot(contains('authorization-code-secret')));
    expect(request.toString(), contains('authorizationCode: <redacted>'));
  });
}

final class _PermissionPolicy implements LaunchPermissionPolicy {
  const _PermissionPolicy();

  @override
  Set<LaunchSecurityPolicy> policiesFor(
    AgentProtocol protocol,
    ExecutionTransport transport,
  ) => {LaunchSecurityPolicy.fullAccess};

  @override
  bool supportsUserConfiguration(
    AgentProtocol protocol,
    ExecutionTransport transport,
  ) => true;
}

final class _SecretMaterializer implements SecretMaterializer {
  const _SecretMaterializer();

  @override
  Future<MaterializedSecurity> materialize(
    SecurityPlan plan,
    SecretMaterializationContext context,
  ) async => MaterializedSecurity();
}
