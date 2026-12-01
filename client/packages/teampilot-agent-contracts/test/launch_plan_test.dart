import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('launch digest is deterministic and covers config blob content', () {
    final first = _launchPlan(byte: 1);
    final same = _launchPlan(byte: 1);
    final changed = _launchPlan(byte: 2);

    expect(first.digest, same.digest);
    expect(first.digest, isNot(changed.digest));
    expect(first.toJson(), same.toJson());
  });

  test(
    'launch digest covers target path semantics and channel requirements',
    () {
      final base = _launchPlan(byte: 1);
      final otherTarget = LaunchPlan(
        intent: _intent(workPath: r'C:\work'),
        spawn: base.spawn,
        config: base.config,
        protocol: base.protocol,
        security: base.security,
      );
      final changedChannel = LaunchPlan(
        intent: base.intent,
        spawn: SpawnPlan(
          executable: base.spawn.executable,
          arguments: base.spawn.arguments,
          environment: base.spawn.environment,
          workingDirectory: base.spawn.workingDirectory,
          channelRequirements: const ChannelRequirements(
            requiresPty: true,
            supportsInput: true,
            supportsOutput: true,
            supportsError: false,
          ),
        ),
        config: base.config,
        protocol: base.protocol,
        security: base.security,
      );
      expect(base.digest, isNot(otherTarget.digest));
      expect(base.digest, isNot(changedChannel.digest));
    },
  );

  test('launch digest distinguishes credential reference kinds', () {
    final oauth = _launchPlan(
      byte: 1,
      credentialReference: const CredentialReference(id: 'ref', kind: 'oauth'),
    );
    final apiKey = _launchPlan(
      byte: 1,
      credentialReference: const CredentialReference(
        id: 'ref',
        kind: 'api-key',
      ),
    );

    expect(oauth.digest, isNot(apiKey.digest));
  });

  test('provider options are an immutable snapshot', () {
    final options = {'MODE': 'safe'};
    final plan = _launchPlan(
      byte: 1,
      provider: ProviderSelection(id: 'fake', options: options),
    );
    final digest = plan.digest;
    final json = plan.toJson();
    options['MODE'] = 'changed';

    expect(plan.intent.provider.options, {'MODE': 'safe'});
    expect(plan.digest, digest);
    expect(plan.toJson(), json);
    expect(
      () => plan.intent.provider.options['MODE'] = 'late',
      throwsUnsupportedError,
    );
  });

  test('seat identity is shared and immutable', () {
    const seat = SeatScope(sessionId: 'session', memberId: 'member');
    const sameSeat = SeatScope(sessionId: 'session', memberId: 'member');
    expect(seat, sameSeat);
    expect(seat.hashCode, sameSeat.hashCode);
    expect(_intent().seat, same(seat));
  });
}

LaunchPlan _launchPlan({
  required int byte,
  ProviderSelection? provider,
  CredentialReference? credentialReference,
}) {
  final blob = PlanBlob.fromBytes([byte]);
  return LaunchPlan(
    intent: _intent(provider: provider),
    spawn: SpawnPlan(
      executable: 'fake',
      arguments: ['--acp'],
      environment: {'MODE': 'test'},
      workingDirectory: '/work',
      channelRequirements: ChannelRequirements(
        requiresPty: false,
        supportsInput: true,
        supportsOutput: true,
        supportsError: true,
      ),
    ),
    config: ApplyPlan(
      workRoot: RootedPath.inPlane('/config', addressing: PathAddressing.posix),
      operations: [
        WriteBytes(
          id: 'write',
          path: RelativePath.parse('file', addressing: PathAddressing.posix),
          blobDigest: blob.digest,
        ),
      ],
      blobs: [blob],
    ),
    protocol: const ProtocolPlan(protocol: AgentProtocol.acp),
    security: SecurityPlan(
      policy: LaunchSecurityPolicy.fullAccess,
      secrets: [
        if (credentialReference != null)
          SecretRequirement(
            reference: credentialReference,
            destination: const EnvironmentSecretDestination('TOKEN'),
            ttl: const Duration(minutes: 1),
          ),
      ],
    ),
  );
}

LaunchIntent _intent({
  String workPath = '/work',
  ProviderSelection? provider,
}) => LaunchIntent(
  agentId: const AgentId('fake'),
  seat: const SeatScope(sessionId: 'session', memberId: 'member'),
  target: WorkTargetRef(
    id: 'local',
    kind: WorkTargetKind.local,
    path: workPath,
    configDirectory: '/config',
    environment: const {'NON_SECRET': 'value'},
  ),
  protocol: AgentProtocol.acp,
  transport: ExecutionTransport.localPipe,
  provider: provider ?? ProviderSelection(id: 'fake'),
  model: const ModelSelection(id: 'fake', providerId: 'fake'),
  security: SecurityPolicyRequest(policy: LaunchSecurityPolicy.fullAccess),
  resources: [ResourceRequest(id: 'skill', kind: ResourceKind.skill)],
);
