import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import 'support/apply_test_support.dart';

part 'security_plan_builder_cases.dart';

void main() {
  test(
    'permission policy receives the exact protocol transport pair',
    () async {
      final permission = _PermissionPolicy(
        supported: {
          (AgentProtocol.acp, ExecutionTransport.localPipe): {
            LaunchSecurityPolicy.ask,
          },
        },
      );
      final builder = _builder(permission: permission);
      final intent = _intent(
        security: SecurityPolicyRequest(policy: LaunchSecurityPolicy.ask),
      );

      final result = await builder.build(intent, _resourcePlan());

      expect(result.security.policy, LaunchSecurityPolicy.ask);
      expect(permission.calls, [
        (AgentProtocol.acp, ExecutionTransport.localPipe),
      ]);
    },
  );

  test(
    'unsupported permission fails before trust or secret planning',
    () async {
      final permission = _PermissionPolicy(
        supported: {
          (AgentProtocol.acp, ExecutionTransport.localPipe): {
            LaunchSecurityPolicy.fullAccess,
          },
        },
      );
      final builder = _builder(
        permission: permission,
        fileSystem: const _ThrowingFileSystem(),
      );

      await expectLater(
        builder.build(
          _intent(
            protocol: AgentProtocol.headless,
            transport: ExecutionTransport.container,
            security: SecurityPolicyRequest(
              policy: LaunchSecurityPolicy.ask,
              trust: TrustPolicy(enabled: true, directories: ['/work']),
            ),
          ),
          _resourcePlan(),
        ),
        throwsA(
          isA<SecurityPlanningException>().having(
            (error) => error.code,
            'code',
            'permission_unsupported',
          ),
        ),
      );
      expect(permission.calls, [
        (AgentProtocol.headless, ExecutionTransport.container),
      ]);
    },
  );

  runSecurityPlanBuilderTrustTests();

  test(
    'disabled trust returns an empty plan without reading the filesystem',
    () async {
      final result = await _builder(
        fileSystem: const _ThrowingFileSystem(),
      ).build(_intent(), _resourcePlan());

      expect(result.config.operations.map((operation) => operation.id), [
        'base',
      ]);
      expect(result.config.blobs, isEmpty);
      expect(result.security.trust.enabled, isFalse);
    },
  );

  test(
    'disabled trust tolerates a root its declared path style cannot describe',
    () async {
      // Regression: personal ACP/TUI/headless seats request TrustPolicy.empty
      // while their plan root is a local Windows drive path. A disabled policy
      // is a no-op, so it must not fail the launch on a root/style mismatch.
      final result = await _builder(
        fileSystem: const _ThrowingFileSystem(),
      ).build(
        _intent(configDirectory: r'C:\config'),
        _resourcePlan(root: r'C:\config'),
      );

      expect(result.config.operations.map((operation) => operation.id), [
        'base',
      ]);
      expect(result.security.trust.enabled, isFalse);
    },
  );

  test(
    'trust planning fails closed for invalid roots paths and documents',
    () async {
      final invalidCodec = _TrustCodec(relativePath: '../trust.json');
      await expectLater(
        _builder(codec: invalidCodec).build(
          _intent(
            security: SecurityPolicyRequest(
              policy: LaunchSecurityPolicy.fullAccess,
              trust: TrustPolicy(enabled: true, directories: ['/work']),
            ),
          ),
          _resourcePlan(),
        ),
        _planFailure('trust_root_invalid'),
      );
      await expectLater(
        _builder().build(
          _intent(
            security: SecurityPolicyRequest(
              policy: LaunchSecurityPolicy.fullAccess,
              trust: TrustPolicy(enabled: true),
            ),
          ),
          _resourcePlan(),
        ),
        _planFailure('trust_directories_missing'),
      );

      final directoryFileSystem = MemoryFileSystem(root: '/config')
        ..directories.add('/config/trust.json');
      await expectLater(
        _builder(fileSystem: directoryFileSystem).build(
          _intent(
            security: SecurityPolicyRequest(
              policy: LaunchSecurityPolicy.fullAccess,
              trust: TrustPolicy(enabled: true, directories: ['/work']),
            ),
          ),
          _resourcePlan(),
        ),
        _planFailure('trust_document_invalid'),
      );
      await expectLater(
        _builder(codec: _TrustCodec(emptyPlan: true)).build(
          _intent(
            security: SecurityPolicyRequest(
              policy: LaunchSecurityPolicy.fullAccess,
              trust: TrustPolicy(enabled: true, directories: ['/work']),
            ),
          ),
          _resourcePlan(),
        ),
        _planFailure('trust_plan_invalid'),
      );
    },
  );

  test(
    'secret requirements reject invalid TTL mode and destinations',
    () async {
      final reference = const CredentialReference(id: 'ref', kind: 'oauth');
      final invalid = <(String, SecretRequirement)>[
        (
          'secret_ttl_invalid',
          SecretRequirement(
            reference: reference,
            destination: const EnvironmentSecretDestination('TOKEN'),
            ttl: Duration.zero,
          ),
        ),
        (
          'secret_mode_invalid',
          SecretRequirement(
            reference: reference,
            destination: const FileSecretDestination('token.txt'),
            ttl: const Duration(minutes: 1),
            mode: 416,
          ),
        ),
        (
          'secret_environment_invalid',
          SecretRequirement(
            reference: reference,
            destination: const EnvironmentSecretDestination('BAD-KEY'),
            ttl: const Duration(minutes: 1),
          ),
        ),
        for (final path in [
          '../token',
          '/tmp/token',
          r'C:\token',
          'NUL',
          'NUL ',
          '.. ',
          'token.',
          'token:stream',
        ])
          (
            'secret_path_invalid',
            SecretRequirement(
              reference: reference,
              destination: FileSecretDestination(path),
              ttl: const Duration(minutes: 1),
            ),
          ),
      ];

      for (final (code, secret) in invalid) {
        await expectLater(
          _builder().build(
            _intent(
              security: SecurityPolicyRequest(
                policy: LaunchSecurityPolicy.fullAccess,
                secrets: [secret],
              ),
            ),
            _resourcePlan(),
          ),
          _planFailure(code),
        );
      }
    },
  );

  test('duplicate secret destinations are rejected', () async {
    const reference = CredentialReference(id: 'ref', kind: 'oauth');
    final secret = SecretRequirement(
      reference: reference,
      destination: const EnvironmentSecretDestination('TOKEN'),
      ttl: const Duration(minutes: 1),
    );

    await expectLater(
      _builder().build(
        _intent(
          security: SecurityPolicyRequest(
            policy: LaunchSecurityPolicy.fullAccess,
            secrets: [secret, secret],
          ),
        ),
        _resourcePlan(),
      ),
      _planFailure('secret_destination_duplicate'),
    );
  });

  test(
    'Windows secret destinations reject case and separator aliases',
    () async {
      const reference = CredentialReference(id: 'ref', kind: 'oauth');
      final intent = _intent(
        security: SecurityPolicyRequest(
          policy: LaunchSecurityPolicy.fullAccess,
          secrets: [
            SecretRequirement(
              reference: reference,
              destination: const FileSecretDestination(r'secrets\token'),
              ttl: const Duration(minutes: 1),
            ),
            SecretRequirement(
              reference: reference,
              destination: const FileSecretDestination('SECRETS/TOKEN'),
              ttl: const Duration(minutes: 1),
            ),
          ],
        ),
      );

      await expectLater(
        _builder(addressing: PathAddressing.windows).build(
          intent,
          _resourcePlan(root: r'C:\config'),
        ),
        _planFailure('secret_destination_duplicate'),
      );
    },
  );

  test('resource and trust plans merge in order with preconditions', () async {
    final baseBlob = PlanBlob.fromBytes([1]);
    final resource = ApplyPlan(
      workRoot: '/config',
      operations: [
        WriteBytes(id: 'base', path: 'base.bin', blobDigest: baseBlob.digest),
      ],
      blobs: [baseBlob],
      preconditions: const [PathExists(path: 'ready')],
    );
    final intent = _intent(
      security: SecurityPolicyRequest(
        policy: LaunchSecurityPolicy.fullAccess,
        trust: TrustPolicy(enabled: true, directories: ['/work']),
        network: NetworkPolicy(allowNetwork: false),
        workspace: WorkspaceAccessPolicy(allowWrites: false),
      ),
    );

    final result = await _builder().build(intent, resource);

    expect(result.config.operations.map((operation) => operation.id), [
      'base',
      'trust',
    ]);
    expect(result.config.blobs, hasLength(2));
    expect(result.config.preconditions, [
      const PathExists(path: 'ready'),
      const PathAbsent(path: 'trust.json'),
    ]);
    expect(result.security.network.allowNetwork, isFalse);
    expect(result.security.workspace.allowWrites, isFalse);
  });

  test('plan merge rejects envelope operation and blob conflicts', () async {
    final duplicateOperation = ApplyPlan(
      workRoot: '/config',
      operations: const [AddEnvironment(id: 'trust', name: 'A', value: 'a')],
    );
    final collision = PlanBlob(digest: 'same-digest', bytes: [1]);
    final collidingResource = ApplyPlan(
      workRoot: '/config',
      operations: const [],
      blobs: [
        PlanBlob(digest: 'same-digest', bytes: [2]),
      ],
    );
    final trustedIntent = _intent(
      security: SecurityPolicyRequest(
        policy: LaunchSecurityPolicy.fullAccess,
        trust: TrustPolicy(enabled: true, directories: ['/work']),
      ),
    );

    await expectLater(
      _builder().build(trustedIntent, duplicateOperation),
      _planFailure('operation_id_invalid'),
    );
    await expectLater(
      _builder(
        codec: _TrustCodec(collisionDigest: 'same-digest', collisionBytes: [1]),
      ).build(trustedIntent, collidingResource),
      _planFailure('blob_digest_collision'),
    );
    await expectLater(
      _builder().build(
        trustedIntent,
        ApplyPlan(
          workRoot: '/other',
          operations: const [],
        ),
      ),
      _planFailure('trust_root_mismatch'),
    );
    expect(collision.contentAddressed, isFalse);
  });

  test('security metadata never contains credential lease material', () async {
    const token = 'super-secret-access-token';
    final lease = CredentialLease(
      accessToken: token,
      expiresAt: DateTime.utc(2026, 11, 26, 13),
      epoch: 1,
    );
    final intent = _intent(
      security: SecurityPolicyRequest(
        policy: LaunchSecurityPolicy.fullAccess,
        secrets: [
          SecretRequirement(
            reference: CredentialReference(id: 'opaque-ref', kind: 'oauth'),
            destination: EnvironmentSecretDestination('TOKEN'),
            ttl: Duration(minutes: 1),
          ),
        ],
      ),
    );

    final result = await _builder().build(intent, _resourcePlan());
    final encoded = result.security.toJson().toString();

    expect(lease.toString(), isNot(contains(token)));
    expect(encoded, isNot(contains(token)));
    expect(encoded, contains('opaque-ref'));
    expect(encoded, contains('TOKEN'));
  });
}

SecurityPlanBuilder _builder({
  _PermissionPolicy? permission,
  _TrustCodec? codec,
  AgentWritableFileSystem? fileSystem,
  PathAddressing addressing = PathAddressing.posix,
}) => SecurityPlanBuilder(
  permissionPolicy: permission ?? _PermissionPolicy(),
  trustProvisioner: WorkspaceTrustProvisioner(
    codec: codec ?? _TrustCodec(),
    fileSystem:
        fileSystem ?? MemoryFileSystem(root: '/config', addressing: addressing),
  ),
  addressing: addressing,
);

LaunchIntent _intent({
  AgentProtocol protocol = AgentProtocol.acp,
  ExecutionTransport transport = ExecutionTransport.localPipe,
  PathAddressing addressing = PathAddressing.posix,
  SecurityPolicyRequest security = SecurityPolicyRequest.fullAccess,
  String? configDirectory,
}) => LaunchIntent(
  agentId: const AgentId('fake'),
  seat: const SeatScope(sessionId: 'session', memberId: 'member'),
  target: WorkTargetRef(
    id: 'local',
    kind: WorkTargetKind.local,
    path: addressing == PathAddressing.windows ? r'C:\work' : '/work',
    configDirectory:
        configDirectory ??
        (addressing == PathAddressing.windows ? r'C:\config' : '/config'),
  ),
  protocol: protocol,
  transport: transport,
  provider: ProviderSelection(id: 'fake'),
  model: const ModelSelection(id: 'fake'),
  security: security,
);

ApplyPlan _resourcePlan({String root = '/config'}) => ApplyPlan(
  workRoot: root,
  operations: const [AddEnvironment(id: 'base', name: 'BASE', value: 'base')],
);

Matcher _planFailure(String code) => throwsA(
  isA<Exception>().having(
    (error) => switch (error) {
      PlanApplyException(:final code) => code,
      SecurityPlanningException(:final code) => code,
      _ => null,
    },
    'code',
    code,
  ),
);

final class _PermissionPolicy implements LaunchPermissionPolicy {
  _PermissionPolicy({this.supported});

  final Map<(AgentProtocol, ExecutionTransport), Set<LaunchSecurityPolicy>>?
  supported;
  final calls = <(AgentProtocol, ExecutionTransport)>[];

  @override
  Set<LaunchSecurityPolicy> policiesFor(
    AgentProtocol protocol,
    ExecutionTransport transport,
  ) {
    calls.add((protocol, transport));
    return supported?[(protocol, transport)] ??
        {LaunchSecurityPolicy.fullAccess};
  }

  @override
  bool supportsUserConfiguration(
    AgentProtocol protocol,
    ExecutionTransport transport,
  ) => true;
}

final class _TrustCodec implements TrustPolicyCodec {
  _TrustCodec({
    this.format = TrustPolicyFormat.json,
    this.relativePath = 'trust.json',
    this.emptyPlan = false,
    this.collisionDigest,
    this.collisionBytes,
  });

  static const _root = '/config';

  @override
  final TrustPolicyFormat format;
  @override
  final String relativePath;
  final bool emptyPlan;
  final String? collisionDigest;
  final List<int>? collisionBytes;
  TrustPolicyDocument? lastMerged;

  static const _formats = DartConfigFormatCodec();

  @override
  TrustPolicyDocument decode(List<int> bytes) =>
      _TrustDocument(switch (format) {
        TrustPolicyFormat.json => _formats.decodeJson(bytes),
        TrustPolicyFormat.toml => _formats.decodeToml(bytes),
        TrustPolicyFormat.text => throw UnsupportedError('text trust codec'),
      });

  @override
  TrustPolicyDocument merge(
    TrustPolicyDocument? current,
    TrustPolicy requested,
  ) {
    final fields = <String, Object?>{
      if (current is _TrustDocument) ...current.fields,
    };
    final projects = <String, Object?>{
      if (fields['projects'] is Map<String, Object?>)
        ...fields['projects'] as Map<String, Object?>,
    };
    for (final directory in requested.directories) {
      projects[directory] = {'trusted': true};
    }
    fields['projects'] = projects;
    return lastMerged = _TrustDocument(fields);
  }

  @override
  ConfigPlan createPlan(
    TrustPolicyDocument document, {
    required String configRoot,
    required PathAddressing addressing,
  }) {
    if (emptyPlan) {
      return ApplyPlan(
        workRoot: configRoot,
        operations: const [],
      );
    }
    final fields = (document as _TrustDocument).fields;
    final bytes = switch (format) {
      TrustPolicyFormat.json => _formats.encodeJson(fields),
      TrustPolicyFormat.toml => _formats.encodeToml(fields),
      TrustPolicyFormat.text => throw UnsupportedError('text trust codec'),
    };
    final blob = collisionDigest == null
        ? PlanBlob.fromBytes(bytes)
        : PlanBlob(
            digest: collisionDigest!,
            bytes: Uint8List.fromList(collisionBytes ?? const []),
          );
    final operation = format == TrustPolicyFormat.toml
        ? WriteToml(id: 'trust', path: relativePath, blobDigest: blob.digest)
        : WriteJson(id: 'trust', path: relativePath, blobDigest: blob.digest);
    return ApplyPlan(
      workRoot: _root,
      operations: [operation],
      blobs: [blob],
      preconditions: [PathAbsent(path: relativePath)],
    );
  }
}

final class _TrustDocument implements TrustPolicyDocument {
  _TrustDocument(Map<String, Object?> fields)
    : fields = Map.unmodifiable(
        PlanCanonicalCodec.canonicalize(fields) as Map<String, Object?>,
      );

  final Map<String, Object?> fields;
}
