import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot/services/chat/launch/session/member_acp_stamp.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import 'package:teampilot/services/host/agent_catalog.dart';
import '../../../../support/member_acp_seed.dart';

void main() {
  final executionCapabilities = AgentCatalog.instance.executionCapabilities;

  List<SessionMemberBinding> stamp({
    required List<SessionMemberBinding> members,
    required Map<String, String> targets,
  }) => stampMemberAcp(
    executionCapabilities: executionCapabilities,
    members: members,
    memberTargets: targets,
    acpSeed: memberAcpSeedOf({'claude': false, 'codex': false}),
  );

  // `AgentCatalog.instance` lazily installs the built-in CLIs (including
  // Qoder's ACP-only transport), so no per-test registry install is needed.
  test('qoder is registered ACP-only', () {
    final registry = AgentCatalog.instance;
    expect(registry.launchesAcpOnly(const AgentId('qoder')), isTrue);
    expect(
      registry.supportsProtocol(const AgentId('qoder'), AgentProtocol.acp),
      isTrue,
    );
  });

  test('local mixed qoder seat is stamped ACP without a preference', () {
    final stamped = stamp(
      members: [
        SessionMemberBinding(
          rosterMemberId: 'r1',
          taskId: 't1',
          cli: AgentId('qoder'),
        ),
      ],
      targets: const {'r1': 'local'},
    );
    expect(stamped.single.isAcp, isTrue);
  });

  test('qoder seat stays off on WSL', () {
    final stamped = stamp(
      members: [
        SessionMemberBinding(
          rosterMemberId: 'r1',
          taskId: 't1',
          cli: AgentId('qoder'),
        ),
      ],
      targets: const {'r1': 'wsl:Ubuntu'},
    );
    expect(stamped.single.isAcp, isFalse);
  });

  test('qoder seat without a placement binding stays PTY', () {
    final stamped = stamp(
      members: [
        SessionMemberBinding(
          rosterMemberId: 'r1',
          taskId: 't1',
          cli: AgentId('qoder'),
        ),
      ],
      targets: const {},
    );
    expect(stamped.single.isAcp, isFalse);
  });

  test('ssh qoder seat is stamped ACP', () {
    final stamped = stamp(
      members: [
        SessionMemberBinding(
          rosterMemberId: 'r1',
          taskId: 't1',
          cli: AgentId('qoder'),
        ),
      ],
      targets: const {'r1': 'ssh:prod'},
    );
    expect(stamped.single.isAcp, isTrue);
  });

  test('mixed qoder/codebuddy/claude team stamps only ACP-only seats', () {
    final stamped = stamp(
      members: [
        SessionMemberBinding(
          rosterMemberId: 'r1',
          taskId: 't1',
          cli: AgentId('qoder'),
        ),
        SessionMemberBinding(
          rosterMemberId: 'r2',
          taskId: 't2',
          cli: AgentId('codebuddy'),
        ),
        SessionMemberBinding(
          rosterMemberId: 'r3',
          taskId: 't3',
          cli: AgentId('claude'),
        ),
      ],
      targets: const {'r1': 'local', 'r2': 'local', 'r3': 'local'},
    );
    expect(stamped.map((m) => m.isAcp), [true, true, false]);
  });
}
