import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/pages/home_workspace/workspace/acp_compose_permission.dart';
import 'package:teampilot/services/chat/launch/session/member_acp_stamp.dart';
import 'package:teampilot/services/chat/launch/session/session_provisional_builder.dart';
import '../../../../support/member_acp_seed.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;

/// Antigravity is ACP-only on personal desktop and forced to ACP for mixed-team
/// local seats; Android never launches personal ACP.
void main() {
  final executionCapabilities = AgentCatalog.instance.executionCapabilities;
  final workspace = Workspace(
    workspaceId: 'ws-1',
    createdAt: 0,
    folders: [WorkspaceFolder(path: '/repo/main')],
  );

  group('personal sessions', () {
    test('AppSession stores an explicit ACP protocol', () {
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'ws-1',
        cli: AgentId('antigravity'),
        createdAt: 0,
        protocol: AgentProtocol.acp,
      );
      expect(session.isAcp, isTrue);
    });

    test('provisional builder infers acp for Antigravity', () {
      final session = buildProvisionalSession(
        executionCapabilities: executionCapabilities,
        registry: AgentCatalog.instance,
        sessionId: 's1',
        workspace: workspace,
        isPersonal: true,
        usesPosixPaths: true,
        cli: const AgentId('antigravity'),
      );
      expect(session.isAcp, isTrue);
    });

    test('team session does not infer acp from the CLI', () {
      final session = buildProvisionalSession(
        executionCapabilities: executionCapabilities,
        registry: AgentCatalog.instance,
        sessionId: 's1',
        workspace: workspace,
        isPersonal: false,
        usesPosixPaths: true,
        cli: const AgentId('antigravity'),
        sessionTeamId: 'team-1',
      );
      expect(session.isAcp, isFalse);
    });

    test('willLaunchAcp accepts local and SSH, rejects WSL', () {
      expect(
        willLaunchAcp(
          executionCapabilities: executionCapabilities,
          cli: const AgentId('antigravity'),
          requested: false,
          targetId: 'local',
        ),
        isTrue,
      );
      expect(
        willLaunchAcp(
          executionCapabilities: executionCapabilities,
          cli: const AgentId('antigravity'),
          requested: false,
          targetId: 'ssh:prod',
        ),
        isTrue,
      );
      expect(
        willLaunchAcp(
          executionCapabilities: executionCapabilities,
          cli: const AgentId('antigravity'),
          requested: false,
          targetId: 'wsl:Ubuntu',
        ),
        isFalse,
      );
    });
  });

  group('mixed-team seats', () {
    SessionMemberBinding member(String id) => SessionMemberBinding(
      rosterMemberId: id,
      taskId: 'task-$id',
      cli: AgentId('antigravity'),
    );

    test('resolveMemberBindingAcp forces ACP for a local seat', () {
      expect(
        resolveMemberBindingAcp(
          executionCapabilities: executionCapabilities,
          cli: AgentId('antigravity'),
          targetId: 'local',
          requested: false,
        ),
        isTrue,
      );
    });

    test('resolveMemberBindingAcp accepts SSH and rejects WSL seats', () {
      expect(
        resolveMemberBindingAcp(
          executionCapabilities: executionCapabilities,
          cli: AgentId('antigravity'),
          targetId: 'ssh:prod',
          requested: false,
        ),
        isTrue,
      );
      expect(
        resolveMemberBindingAcp(
          executionCapabilities: executionCapabilities,
          cli: AgentId('antigravity'),
          targetId: 'wsl:Ubuntu',
          requested: true,
        ),
        isFalse,
      );
    });

    test('stampMemberAcp forces ACP for a local Antigravity seat', () {
      final stamped = stampMemberAcp(
        executionCapabilities: executionCapabilities,
        members: [member('agy')],
        memberTargets: const {'agy': 'local'},
        acpSeed: memberAcpSeedOf({'claude': false, 'codex': false}),
      );
      expect(stamped.single.isAcp, isTrue);
    });

    test('stampMemberAcp keeps ACP off on WSL', () {
      final stamped = stampMemberAcp(
        executionCapabilities: executionCapabilities,
        members: [member('agy')],
        memberTargets: const {'agy': 'wsl:Ubuntu'},
        acpSeed: memberAcpSeedOf({'claude': false, 'codex': false}),
      );
      expect(stamped.single.isAcp, isFalse);
    });
  });
}
