import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import 'support/apply_test_support.dart';

void main() {
  test(
    'builds deterministic launch plan and folds ordered environment',
    () async {
      final planner = _planner(_Provider());
      final first = await planner.build(_intent());
      final second = await planner.build(_intent());

      expect(first.digest, second.digest);
      expect(first.config, isA<ApplyPlan>());
      expect(first.spawn.environment, {'BASE': 'base', 'MODE': 'second'});
      expect(first.protocol.protocol, AgentProtocol.acp);
      expect(first.security.policy, LaunchSecurityPolicy.fullAccess);
      expect(first.diagnostics, isEmpty);
    },
  );

  test('rejects unsupported protocol transport pairs', () async {
    await expectLater(
      _planner(_Provider()).build(
        _intent(
          protocol: AgentProtocol.headless,
          transport: ExecutionTransport.localPipe,
        ),
      ),
      throwsA(
        isA<LaunchPlanningException>().having(
          (error) => error.diagnostics.map((entry) => entry.code),
          'codes',
          contains('unsupported_launch'),
        ),
      ),
    );
  });

  test('rejects target transport mismatch', () async {
    await expectLater(
      _planner(
        _Provider(),
      ).build(_intent(transport: ExecutionTransport.sshExec)),
      throwsA(
        isA<LaunchPlanningException>().having(
          (error) => error.diagnostics.map((entry) => entry.code),
          'codes',
          contains('target_transport_mismatch'),
        ),
      ),
    );
  });

  test('fails closed when remote target staging facts are missing', () async {
    final target = WorkTargetRef(
      id: 'remote',
      kind: WorkTargetKind.ssh,
      path: '/work',
      pathStyle: PlanPathStyle.posix,
    );
    await expectLater(
      _planner(
        _Provider(),
      ).build(_intent(target: target, transport: ExecutionTransport.sshExec)),
      throwsA(
        isA<LaunchPlanningException>().having(
          (error) => error.diagnostics.map((entry) => entry.code),
          'codes',
          containsAll([
            'remote_executable_missing',
            'remote_config_missing',
            'remote_environment_missing',
          ]),
        ),
      ),
    );
  });

  test('rejects a PTY requirement on a pipe transport', () async {
    await expectLater(
      _planner(
        _Provider(),
        spawnContributor: const _SpawnContributor(
          channelRequirements: ChannelRequirements(
            requiresPty: true,
            supportsInput: true,
            supportsOutput: true,
            supportsError: true,
          ),
        ),
      ).build(_intent()),
      _failsWith('spawn_pty_mismatch'),
    );
  });

  test('rejects a pipe channel on a PTY transport', () async {
    await expectLater(
      _planner(
        _Provider(),
        compatibleLaunches: {
          ProtocolTransportPair(
            protocol: AgentProtocol.acp,
            transport: ExecutionTransport.localPty,
          ),
        },
      ).build(_intent(transport: ExecutionTransport.localPty)),
      _failsWith('spawn_pty_mismatch'),
    );
  });

  test('accepts matching PTY transport requirements', () async {
    final plan = await _planner(
      _Provider(),
      compatibleLaunches: {
        ProtocolTransportPair(
          protocol: AgentProtocol.acp,
          transport: ExecutionTransport.localPty,
        ),
      },
      spawnContributor: const _SpawnContributor(
        channelRequirements: ChannelRequirements(
          requiresPty: true,
          supportsInput: true,
          supportsOutput: true,
          supportsError: true,
        ),
      ),
    ).build(_intent(transport: ExecutionTransport.localPty));

    expect(plan.spawn.channelRequirements.requiresPty, true);
  });

  test('accepts a fully staged remote target', () async {
    final plan = await _remotePlanner().build(_remoteIntent());

    expect(plan.spawn.executable, 'fake');
    expect(plan.spawn.workingDirectory, '/work');
    expect(plan.spawn.environment, {'BASE': 'base', 'MODE': 'second'});
  });

  test('rejects a remote executable mismatch', () async {
    await expectLater(
      _remotePlanner(executable: 'other').build(_remoteIntent()),
      _failsWith('remote_executable_mismatch'),
    );
  });

  test('rejects a remote working directory mismatch', () async {
    await expectLater(
      _remotePlanner(workingDirectory: '/other').build(_remoteIntent()),
      _failsWith('remote_work_root_mismatch'),
    );
  });

  test('rejects a remote environment mismatch', () async {
    await expectLater(
      _remotePlanner(
        environment: const {'BASE': 'other'},
      ).build(_remoteIntent()),
      _failsWith('remote_environment_mismatch'),
    );
  });

  test('rejects a spawn without input or output channels', () async {
    await expectLater(
      _planner(
        _Provider(),
        spawnContributor: const _SpawnContributor(
          channelRequirements: ChannelRequirements(
            requiresPty: false,
            supportsInput: false,
            supportsOutput: false,
            supportsError: true,
          ),
        ),
      ).build(_intent()),
      _failsWith('spawn_channel_incomplete'),
    );
  });

  test('rejects an empty spawn executable or working directory', () async {
    await expectLater(
      _planner(
        _Provider(),
        spawnContributor: const _SpawnContributor(
          executable: '',
          workingDirectory: '',
        ),
      ).build(_intent()),
      _failsWith('spawn_incomplete'),
    );
  });

  test(
    'trust operations are planned before spawn environment validation',
    () async {
      const token = 'super-secret-access-token';
      final lease = CredentialLease(
        accessToken: token,
        expiresAt: DateTime.utc(2026, 11, 26, 13),
        epoch: 1,
      );
      final planner = _planner(
        _Provider(),
        securityPlanBuilder: SecurityPlanBuilder(
          permissionPolicy: const _PermissionPolicy(),
          trustProvisioner: WorkspaceTrustProvisioner(
            codec: const _TrustCodec(environmentValue: 'trusted'),
            fileSystem: MemoryFileSystem(root: '/config'),
          ),
        ),
      );

      final plan = await planner.build(
        _intent(
          security: SecurityPolicyRequest(
            policy: LaunchSecurityPolicy.fullAccess,
            trust: TrustPolicy(enabled: true, directories: ['/work']),
            secrets: [
              SecretRequirement(
                reference: CredentialReference(id: 'opaque-ref', kind: 'oauth'),
                destination: EnvironmentSecretDestination('API_TOKEN'),
                ttl: Duration(minutes: 1),
              ),
            ],
          ),
        ),
      );
      final encoded = jsonEncode(plan.toJson());

      expect(plan.config.operations.map((operation) => operation.id), [
        'env-one',
        'env-two',
        'trust',
      ]);
      expect(plan.spawn.environment, {
        'BASE': 'base',
        'MODE': 'second',
        'TRUSTED': 'trusted',
      });
      expect(encoded, contains('opaque-ref'));
      expect(encoded, contains('API_TOKEN'));
      expect(encoded, isNot(contains(token)));
      expect(lease.toString(), isNot(contains(token)));
    },
  );

  test('preflight errors prevent resource assembly', () async {
    var assembled = false;
    final planner = _planner(
      _Provider(onProvide: () => assembled = true),
      diagnostics: const [
        AgentDiagnostic(code: 'trust_denied', message: 'not trusted'),
      ],
    );
    await expectLater(
      planner.build(_intent()),
      throwsA(isA<LaunchPlanningException>()),
    );
    expect(assembled, false);
  });
}

LaunchPlanner _planner(
  _Provider provider, {
  List<AgentDiagnostic> diagnostics = const [],
  SpawnPlanContributor spawnContributor = const _SpawnContributor(),
  Set<ProtocolTransportPair>? compatibleLaunches,
  SecurityPlanBuilder? securityPlanBuilder,
}) {
  final launches =
      compatibleLaunches ??
      {
        ProtocolTransportPair(
          protocol: AgentProtocol.acp,
          transport: ExecutionTransport.localPipe,
        ),
      };
  return LaunchPlanner(
    manifest: AgentManifest(
      engineId: 'fake',
      flavorId: 'fake',
      supportedAgentVersions: const {'1'},
      supportedProtocols: {for (final launch in launches) launch.protocol},
      supportedTransports: {for (final launch in launches) launch.transport},
      compatibleLaunches: launches,
      requiredPorts: const {},
      capabilities: const [],
      metadata: const AgentMetadata(
        displayName: 'Fake',
        icon: 'fake',
        usageCategory: 'test',
      ),
    ),
    preflight: _Preflight(diagnostics),
    resourceAssembler: NeutralResourceAssembler([provider]),
    configPlanBuilder: const ConfigPlanBuilder(),
    securityPlanBuilder:
        securityPlanBuilder ??
        SecurityPlanBuilder(
          permissionPolicy: const _PermissionPolicy(),
          trustProvisioner: WorkspaceTrustProvisioner(
            codec: const _TrustCodec(),
            fileSystem: MemoryFileSystem(root: '/config'),
          ),
        ),
    spawnContributor: spawnContributor,
  );
}

LaunchPlanner _remotePlanner({
  String executable = 'fake',
  String workingDirectory = '/work',
  Map<String, String> environment = const {'BASE': 'base'},
}) => _planner(
  _Provider(),
  compatibleLaunches: {
    ProtocolTransportPair(
      protocol: AgentProtocol.acp,
      transport: ExecutionTransport.sshExec,
    ),
  },
  spawnContributor: _SpawnContributor(
    executable: executable,
    workingDirectory: workingDirectory,
    environment: environment,
  ),
);

LaunchIntent _remoteIntent() => _intent(
  target: WorkTargetRef(
    id: 'remote',
    kind: WorkTargetKind.ssh,
    path: '/work',
    pathStyle: PlanPathStyle.posix,
    executable: 'fake',
    configDirectory: '/config',
    environment: {'BASE': 'base'},
  ),
  transport: ExecutionTransport.sshExec,
);

Matcher _failsWith(String code) => throwsA(
  isA<LaunchPlanningException>().having(
    (error) => error.diagnostics.map((entry) => entry.code),
    'codes',
    contains(code),
  ),
);

LaunchIntent _intent({
  WorkTargetRef? target,
  AgentProtocol protocol = AgentProtocol.acp,
  ExecutionTransport transport = ExecutionTransport.localPipe,
  SecurityPolicyRequest security = SecurityPolicyRequest.fullAccess,
}) => LaunchIntent(
  agentId: const AgentId('fake'),
  seat: const SeatScope(sessionId: 'session', memberId: 'member'),
  target:
      target ??
      WorkTargetRef(
        id: 'local',
        kind: WorkTargetKind.local,
        path: '/work',
        configDirectory: '/config',
        pathStyle: PlanPathStyle.posix,
      ),
  protocol: protocol,
  transport: transport,
  provider: ProviderSelection(id: 'fake'),
  model: const ModelSelection(id: 'fake', providerId: 'fake'),
  security: security,
  resources: [ResourceRequest(id: 'a', kind: ResourceKind.skill)],
);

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
  ) => false;
}

final class _TrustCodec implements TrustPolicyCodec {
  const _TrustCodec({this.environmentValue});

  final String? environmentValue;

  @override
  TrustPolicyFormat get format => TrustPolicyFormat.json;

  @override
  String get relativePath => 'trust.json';

  @override
  TrustPolicyDocument decode(List<int> bytes) => const _TrustDocument();

  @override
  TrustPolicyDocument merge(
    TrustPolicyDocument? current,
    TrustPolicy requested,
  ) => const _TrustDocument();

  @override
  ConfigPlan createPlan(
    TrustPolicyDocument document, {
    required String configRoot,
    required PlanPathStyle pathStyle,
  }) => ApplyPlan(
    workRoot: configRoot,
    pathStyle: pathStyle,
    operations: [
      if (environmentValue != null)
        AddEnvironment(id: 'trust', name: 'TRUSTED', value: environmentValue!),
    ],
  );
}

final class _TrustDocument implements TrustPolicyDocument {
  const _TrustDocument();
}

final class _Preflight implements LaunchPreflight {
  const _Preflight(this.diagnostics);

  final List<AgentDiagnostic> diagnostics;

  @override
  Future<List<AgentDiagnostic>> check(
    LaunchIntent intent,
    AgentManifest manifest,
  ) async => diagnostics;
}

final class _SpawnContributor implements SpawnPlanContributor {
  const _SpawnContributor({
    this.executable = 'fake',
    this.environment = const {'BASE': 'base'},
    this.workingDirectory,
    this.channelRequirements = const ChannelRequirements(
      requiresPty: false,
      supportsInput: true,
      supportsOutput: true,
      supportsError: true,
    ),
  });

  final String executable;
  final Map<String, String> environment;
  final String? workingDirectory;
  final ChannelRequirements channelRequirements;

  @override
  SpawnPlan build(LaunchIntent intent, ConfigPlan config) => SpawnPlan(
    executable: executable,
    arguments: const ['--acp'],
    environment: environment,
    workingDirectory: workingDirectory ?? intent.target.path,
    channelRequirements: channelRequirements,
  );
}

final class _Provider implements ResourceProvider {
  _Provider({this.onProvide});

  final void Function()? onProvide;

  @override
  Future<List<ResourceContribution>> provide(ResourceRequest request) async {
    onProvide?.call();
    return [
      ResourceContribution(
        id: 'resource',
        requestId: request.id,
        provenance: const ResourceProvenance(
          sourceId: 'provider',
          kind: ResourceKind.skill,
        ),
        config: ApplyPlan(
          workRoot: '/logical',
          pathStyle: PlanPathStyle.posix,
          operations: const [
            AddEnvironment(id: 'env-one', name: 'MODE', value: 'first'),
            AddEnvironment(id: 'env-two', name: 'MODE', value: 'second'),
          ],
        ),
      ),
    ];
  }
}
