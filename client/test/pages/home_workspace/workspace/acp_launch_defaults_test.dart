import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/pages/home_workspace/workspace/acp_launch_defaults.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_session_actions.dart';
import 'package:teampilot/services/chat/launch/session/launch_acp_policy.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;

void main() {
  final executionCapabilities = AgentCatalog.instance.executionCapabilities;

  group('resolveAcpOnTarget', () {
    test('true for desktop Claude, Cursor, Codex and OpenCode', () {
      for (final cli in [
        const AgentId('claude'),
        const AgentId('cursor'),
        const AgentId('codex'),
        const AgentId('opencode'),
      ]) {
        expect(
          resolveAcpOnTarget(
            executionCapabilities: executionCapabilities,
            cli: cli,
            requested: true,
            targetId: 'local',
          ),
          isTrue,
          reason: '$cli should honour the ACP preference on desktop',
        );
      }
    });

    test('false when not requested, null, or on WSL', () {
      expect(
        resolveAcpOnTarget(
          executionCapabilities: executionCapabilities,
          cli: const AgentId('claude'),
          requested: false,
          targetId: 'local',
        ),
        isFalse,
      );
      expect(
        resolveAcpOnTarget(
          executionCapabilities: executionCapabilities,
          cli: const AgentId('gemini'),
          requested: true,
          targetId: 'ssh:prod',
        ),
        isTrue,
        reason: 'Gemini is ACP-only on a supported target',
      );
      expect(
        resolveAcpOnTarget(
          executionCapabilities: executionCapabilities,
          cli: null,
          requested: true,
          targetId: 'local',
        ),
        isFalse,
      );
      expect(
        resolveAcpOnTarget(
          executionCapabilities: executionCapabilities,
          cli: const AgentId('claude'),
          requested: true,
          targetId: 'wsl:Ubuntu',
        ),
        isFalse,
      );
    });
  });

  group('buildWorkspaceConversationCreateRequest', () {
    final workspace = Workspace(workspaceId: 'ws', createdAt: 1);

    test('personal Codex with ACP requested sets request.acp', () {
      final request = buildWorkspaceConversationCreateRequest(
        workspace: workspace,
        isPersonal: true,
        cli: const AgentId('codex'),
        acp: true,
      );
      expect(request.acp, isTrue);
    });

    test('personal OpenCode with ACP requested sets request.acp', () {
      final request = buildWorkspaceConversationCreateRequest(
        workspace: workspace,
        isPersonal: true,
        cli: const AgentId('opencode'),
        acp: true,
      );
      expect(request.acp, isTrue);
    });

    test('personal Claude with ACP requested sets request.acp', () {
      final request = buildWorkspaceConversationCreateRequest(
        workspace: workspace,
        isPersonal: true,
        cli: const AgentId('claude'),
        acp: true,
      );
      expect(request.acp, isTrue);
    });

    test('defaults to acp false until the caller passes the settings flag', () {
      final request = buildWorkspaceConversationCreateRequest(
        workspace: workspace,
        isPersonal: true,
        cli: const AgentId('claude'),
      );
      expect(request.acp, isFalse);
    });

    test('team create with a null cli never sets request.acp', () {
      // Production passes `identity?.cli`, which is null for team creates;
      // team ACP is seeded per member instead.
      final request = buildWorkspaceConversationCreateRequest(
        workspace: workspace,
        isPersonal: false,
        cli: null,
        acp: true,
      );
      expect(request.acp, isFalse);
    });

    test(
      'request carries the user preference for the repository to resolve',
      () {
        final request = buildWorkspaceConversationCreateRequest(
          workspace: workspace,
          isPersonal: true,
          cli: const AgentId('claude'),
          acp: true,
        );
        expect(request.acp, isTrue);
      },
    );

    test(
      'team create copies the CLI ACP preference and leaves request.acp false',
      () {
        final request = buildWorkspaceConversationCreateRequest(
          workspace: workspace,
          isPersonal: false,
          cli: null,
          acp: true,
          memberAcpSeed: (cli) => switch (cli.value) {
            'claude' => true,
            'codex' => true,
            'cursor' => true,
            'opencode' => true,
            _ => true,
          },
        );
        expect(request.acp, isFalse);
        expect(request.memberAcpSeed(const AgentId('claude')), isTrue);
        expect(request.memberAcpSeed(const AgentId('codex')), isTrue);
        expect(request.memberAcpSeed(const AgentId('cursor')), isTrue);
        expect(request.memberAcpSeed(const AgentId('opencode')), isTrue);
      },
    );

    test('team create seed defaults match preference defaults', () {
      final request = buildWorkspaceConversationCreateRequest(
        workspace: workspace,
        isPersonal: false,
        cli: const AgentId('claude'),
      );
      expect(request.acp, isFalse);
      expect(request.memberAcpSeed(const AgentId('claude')), isTrue);
      expect(request.memberAcpSeed(const AgentId('codex')), isTrue);
      expect(request.memberAcpSeed(const AgentId('cursor')), isTrue);
      expect(request.memberAcpSeed(const AgentId('opencode')), isTrue);
    });
  });

  group('resolveMemberBindingAcp', () {
    test('follows requested on local / ssh / termux; Gemini always', () {
      bool resolve({
        AgentId? cli = const AgentId('claude'),
        bool requested = true,
        String targetId = 'local',
      }) => resolveMemberBindingAcp(
        executionCapabilities: executionCapabilities,
        targetId: targetId,
        cli: cli,
        requested: requested,
      );

      expect(resolve(), isTrue);
      expect(resolve(requested: false), isFalse);
      expect(resolve(cli: const AgentId('codex')), isTrue);
      expect(resolve(cli: const AgentId('gemini'), requested: false), isTrue);
      expect(resolve(cli: const AgentId('opencode')), isTrue);
      expect(
        resolve(cli: const AgentId('opencode'), requested: false),
        isFalse,
      );
      expect(resolve(cli: const AgentId('flashskyai')), isFalse);
      expect(resolve(targetId: 'ssh:prod'), isTrue);
      expect(resolve(targetId: 'termux:default'), isTrue);
    });

    test('WSL has no ACP transport, so its seats stay PTY', () {
      expect(
        resolveMemberBindingAcp(
          executionCapabilities: executionCapabilities,
          targetId: 'wsl:Ubuntu',
          cli: AgentId('claude'),
          requested: true,
        ),
        isFalse,
      );
      expect(
        resolveMemberBindingAcp(
          executionCapabilities: executionCapabilities,
          targetId: 'wsl:Ubuntu',
          cli: AgentId('gemini'),
          requested: true,
        ),
        isFalse,
        reason: 'ACP-only CLIs still need an ACP transport on the target',
      );
    });
  });

  group('stampMemberAcp', () {
    SessionMemberBinding member(AgentId cli, String id) =>
        SessionMemberBinding(rosterMemberId: id, taskId: 'task-$id', cli: cli);

    List<SessionMemberBinding> stamp({
      required List<SessionMemberBinding> members,
      Map<String, String>? targets,
      bool seedClaude = true,
      bool seedCodex = false,
      bool seedCursor = true,
      bool seedOpencode = true,
      LaunchSecurityPolicy acpPermission = LaunchSecurityPolicy.fullAccess,
    }) => stampMemberAcp(
      executionCapabilities: executionCapabilities,
      members: members,
      memberTargets:
          targets ?? {for (final m in members) m.rosterMemberId: 'local'},
      acpSeed: (cli) => switch (cli.value) {
        'claude' => seedClaude,
        'codex' => seedCodex,
        'cursor' => seedCursor,
        'opencode' => seedOpencode,
        _ => true,
      },
      acpPermission: acpPermission,
    );

    test('Claude follows seed on mixed local and stays false when off', () {
      expect(
        stamp(
          members: [member(const AgentId('claude'), 'lead')],
          seedClaude: true,
        ).single.isAcp,
        isTrue,
      );
      expect(
        stamp(
          members: [member(const AgentId('claude'), 'lead')],
          seedClaude: false,
        ).single.isAcp,
        isFalse,
      );
    });

    test('Gemini is true even when both Claude and Codex seeds are false', () {
      expect(
        stamp(
          members: [member(const AgentId('gemini'), 'gem')],
          seedClaude: false,
          seedCodex: false,
          seedCursor: false,
        ).single.isAcp,
        isTrue,
      );
    });

    test('Cursor follows the Cursor ACP preference', () {
      expect(
        stamp(
          members: [member(const AgentId('cursor'), 'cursor')],
          seedCursor: true,
        ).single.isAcp,
        isTrue,
      );
      expect(
        stamp(
          members: [member(const AgentId('cursor'), 'cursor')],
          seedCursor: false,
        ).single.isAcp,
        isFalse,
      );
    });

    test('OpenCode follows the OpenCode ACP preference', () {
      expect(
        stamp(
          members: [member(const AgentId('opencode'), 'oc')],
          seedOpencode: true,
        ).single.isAcp,
        isTrue,
      );
      expect(
        stamp(
          members: [member(const AgentId('opencode'), 'oc')],
          seedOpencode: false,
        ).single.isAcp,
        isFalse,
      );
    });

    test('SSH and native seats follow the seed; WSL seats do not', () {
      expect(
        stamp(
          members: [member(const AgentId('claude'), 'lead')],
          targets: const {'lead': 'ssh:prod'},
        ).single.isAcp,
        isTrue,
      );
      expect(
        stamp(
          members: [member(const AgentId('gemini'), 'gem')],
          targets: const {'gem': 'ssh:prod'},
        ).single.isAcp,
        isTrue,
      );
      expect(
        stamp(
          members: [member(const AgentId('claude'), 'wsl')],
          targets: const {'wsl': 'wsl:Ubuntu'},
        ).single.isAcp,
        isFalse,
      );
    });

    test('ACP seats receive acpPermission seed; PTY seats omit it', () {
      final mixed = stamp(
        members: [
          member(const AgentId('claude'), 'lead'),
          member(const AgentId('flashskyai'), 'pty'),
        ],
        seedClaude: true,
        acpPermission: LaunchSecurityPolicy.ask,
      );
      expect(mixed.first.isAcp, isTrue);
      expect(mixed.first.acpPermission, LaunchSecurityPolicy.ask);
      expect(mixed.last.isAcp, isFalse);
      expect(mixed.last.acpPermission, LaunchSecurityPolicy.fullAccess);
    });
  });

  group('shouldAttachMemberAcp', () {
    test('attaches for a local seat that is ACP', () {
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        createdAt: 1,
        sessionTeam: 't1',
        members: [
          SessionMemberBinding(
            rosterMemberId: 'lead',
            taskId: 't',
            cli: AgentId('claude'),
            protocol: AgentProtocol.acp,
          ),
        ],
      );
      expect(
        shouldAttachMemberAcp(
          executionCapabilities: executionCapabilities,
          session: session,
          memberId: 'lead',
          targetId: 'local',
        ),
        isTrue,
      );
    });

    test('OpenCode attaches for an SSH seat that is ACP', () {
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        createdAt: 1,
        sessionTeam: 't1',
        members: [
          SessionMemberBinding(
            rosterMemberId: 'lead',
            taskId: 't',
            cli: AgentId('opencode'),
            protocol: AgentProtocol.acp,
          ),
        ],
      );
      expect(
        shouldAttachMemberAcp(
          executionCapabilities: executionCapabilities,
          session: session,
          memberId: 'lead',
          targetId: 'ssh:prod',
        ),
        isTrue,
      );
    });

    test('does not attach an ACP seat placed on WSL', () {
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        createdAt: 1,
        sessionTeam: 't1',
        members: [
          SessionMemberBinding(
            rosterMemberId: 'lead',
            taskId: 't',
            cli: AgentId('claude'),
            protocol: AgentProtocol.acp,
          ),
        ],
      );
      expect(
        shouldAttachMemberAcp(
          executionCapabilities: executionCapabilities,
          session: session,
          memberId: 'lead',
          targetId: 'wsl:Ubuntu',
        ),
        isFalse,
      );
    });
  });
}
