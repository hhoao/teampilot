import 'package:teampilot_common/agent_id.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teampilot/cubits/session_preferences_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/pages/home_workspace/workspace/acp_compose_permission.dart';
import 'package:teampilot/services/acp/acp_session.dart';
import 'package:teampilot/repositories/session_preferences_repository.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/widgets/compose/compose_chrome.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import '../../../support/member_acp_seed.dart';

void main() {
  final executionCapabilities = AgentCatalog.instance.executionCapabilities;

  test('willLaunchAcp is true for Gemini and for requested Claude desktop', () {
    expect(
      willLaunchAcp(
        executionCapabilities: executionCapabilities,
        cli: const AgentId('gemini'),
        requested: false,
        targetId: 'local',
      ),
      isTrue,
    );
    expect(
      willLaunchAcp(
        executionCapabilities: executionCapabilities,
        cli: const AgentId('codebuddy'),
        requested: false,
        targetId: 'ssh:box',
      ),
      isTrue,
      reason: 'CodeBuddy is ACP-only on remote targets',
    );
    expect(
      willLaunchAcp(
        executionCapabilities: executionCapabilities,
        cli: const AgentId('codebuddy'),
        requested: true,
        targetId: 'wsl:Ubuntu',
      ),
      isFalse,
    );
    expect(
      willLaunchAcp(
        executionCapabilities: executionCapabilities,
        cli: const AgentId('qoder'),
        requested: false,
        targetId: 'ssh:box',
      ),
      isTrue,
      reason: 'Qoder is ACP-only on remote targets',
    );
    expect(
      willLaunchAcp(
        executionCapabilities: executionCapabilities,
        cli: const AgentId('qoder'),
        requested: true,
        targetId: 'wsl:Ubuntu',
      ),
      isFalse,
    );
    expect(
      willLaunchAcp(
        executionCapabilities: executionCapabilities,
        cli: const AgentId('claude'),
        requested: true,
        targetId: 'ssh:box',
      ),
      isTrue,
    );
    expect(
      willLaunchAcp(
        executionCapabilities: executionCapabilities,
        cli: const AgentId('claude'),
        requested: false,
        targetId: 'local',
      ),
      isFalse,
    );
    expect(
      willLaunchAcp(
        executionCapabilities: executionCapabilities,
        cli: const AgentId('claude'),
        requested: true,
        targetId: 'wsl:Ubuntu',
      ),
      isFalse,
    );
  });

  group('showLandingAcpPermissionChip', () {
    test('true for Gemini personal desktop', () {
      expect(
        showLandingAcpPermissionChip(
          executionCapabilities: executionCapabilities,
          isPersonal: true,
          cli: const AgentId('gemini'),
          requested: false,
          targetId: 'local',
        ),
        isTrue,
      );
    });

    test('false for PTY Claude personal when not requested', () {
      expect(
        showLandingAcpPermissionChip(
          executionCapabilities: executionCapabilities,
          isPersonal: true,
          cli: const AgentId('claude'),
          requested: false,
          targetId: 'local',
        ),
        isFalse,
      );
    });

    test('true for personal Claude when requested', () {
      expect(
        showLandingAcpPermissionChip(
          executionCapabilities: executionCapabilities,
          isPersonal: true,
          cli: const AgentId('claude'),
          requested: true,
          targetId: 'local',
        ),
        isTrue,
      );
    });

    test('false on Android', () {
      expect(
        showLandingAcpPermissionChip(
          executionCapabilities: executionCapabilities,
          isPersonal: true,
          cli: const AgentId('gemini'),
          requested: false,
          targetId: 'wsl:Ubuntu',
        ),
        isFalse,
      );
      expect(
        showLandingAcpPermissionChip(
          executionCapabilities: executionCapabilities,
          isPersonal: true,
          cli: const AgentId('claude'),
          requested: true,
          targetId: 'wsl:Ubuntu',
        ),
        isFalse,
      );
    });

    test('true when stamped mixed members have any acp', () {
      expect(
        showLandingAcpPermissionChip(
          executionCapabilities: executionCapabilities,
          isPersonal: false,
          cli: null,
          requested: false,
          stampedMembers: [
            SessionMemberBinding(
              rosterMemberId: 'lead',
              taskId: 'task-lead',
              cli: AgentId('claude'),
            ),
            SessionMemberBinding(
              rosterMemberId: 'gem',
              taskId: 'task-gem',
              cli: AgentId('gemini'),
              protocol: AgentProtocol.acp,
            ),
          ],
          targetId: 'local',
        ),
        isTrue,
      );
    });

    test('false when all stamped members are PTY', () {
      expect(
        showLandingAcpPermissionChip(
          executionCapabilities: executionCapabilities,
          isPersonal: false,
          cli: null,
          requested: false,
          stampedMembers: [
            SessionMemberBinding(
              rosterMemberId: 'lead',
              taskId: 'task-lead',
              cli: AgentId('claude'),
            ),
            SessionMemberBinding(
              rosterMemberId: 'op',
              taskId: 'task-op',
              cli: AgentId('opencode'),
            ),
          ],
          targetId: 'local',
        ),
        isFalse,
      );
    });
  });

  group('acpComposePermissionControl', () {
    final l10n = AppLocalizationsEn();

    test('returns null when supported is fullAccess only', () {
      expect(
        acpComposePermissionControl(
          current: LaunchSecurityPolicy.fullAccess,
          supported: {LaunchSecurityPolicy.fullAccess},
          l10n: l10n,
          onSelected: (_) {},
        ),
        isNull,
      );
    });

    test('returns control with l10n labels when ask and fullAccess', () {
      final control = acpComposePermissionControl(
        current: LaunchSecurityPolicy.ask,
        supported: {LaunchSecurityPolicy.ask, LaunchSecurityPolicy.fullAccess},
        l10n: l10n,
        onSelected: (_) {},
      );

      expect(control, isNotNull);
      expect(control!.askLabel, l10n.acp.permissionAskLabel);
      expect(control.fullAccessLabel, l10n.acp.permissionFullAccessLabel);
      expect(control.defaultLabel, l10n.acp.permissionAskLabel);
      expect(control.launchSecurityPolicy, LaunchSecurityPolicy.ask);
    });
  });

  group('stampedLandingMembers', () {
    test('mixed Gemini member is stamped acp so landing chip can show', () {
      const team = TeamProfile(
        id: 'team-gem',
        name: 'Gem team',
        teamMode: TeamMode.mixed,
        members: [
          TeamMemberConfig(id: 'gem', name: 'Gem', cli: AgentId('gemini')),
        ],
      );
      final workspace = Workspace(
        workspaceId: 'w1',
        folders: const [WorkspaceFolder(path: '/repo')],
        createdAt: 1,
      );
      final stamped = stampedLandingMembers(
        executionCapabilities: executionCapabilities,
        team: team,
        workspace: workspace,
        acpSeed: memberAcpSeedOf({
          'claude': false,
          'codex': false,
          'cursor': false,
        }),
      );
      expect(stamped, isNotEmpty);
      expect(stamped.any((m) => m.isAcp), isTrue);
      expect(
        showLandingAcpPermissionChip(
          executionCapabilities: executionCapabilities,
          isPersonal: false,
          cli: null,
          requested: false,
          stampedMembers: stamped,
          targetId: 'local',
        ),
        isTrue,
      );
    });

    test('native team members follow the CLI preference', () {
      const team = TeamProfile(
        id: 'team-native',
        name: 'Native',
        members: [
          TeamMemberConfig(id: 'gem', name: 'Gem', cli: AgentId('gemini')),
        ],
      );
      final workspace = Workspace(
        workspaceId: 'w1',
        folders: const [WorkspaceFolder(path: '/repo')],
        createdAt: 1,
      );
      final stamped = stampedLandingMembers(
        executionCapabilities: executionCapabilities,
        team: team,
        workspace: workspace,
      );
      expect(stamped.single.isAcp, isTrue);
    });
  });

  group('buildLandingAcpComposePermissionControl', () {
    final l10n = AppLocalizationsEn();
    final registry = AgentCatalog.instance;

    test('non-null for Gemini personal desktop', () {
      expect(
        showLandingAcpPermissionChip(
          executionCapabilities: executionCapabilities,
          isPersonal: true,
          cli: const AgentId('gemini'),
          requested: false,
          targetId: 'local',
        ),
        isTrue,
      );
      final control = buildLandingAcpComposePermissionControl(
        isPersonal: true,
        launchCli: const AgentId('gemini'),
        requested: false,
        stampedMembers: const [],
        current: LaunchSecurityPolicy.fullAccess,
        registry: registry,
        l10n: l10n,
        onSelected: (_) {},
        targetId: 'local',
      );
      expect(control, isNotNull);
      expect(control!.askLabel, l10n.acp.permissionAskLabel);
    });

    test('null for PTY Claude personal when not requested', () {
      expect(
        buildLandingAcpComposePermissionControl(
          isPersonal: true,
          launchCli: const AgentId('claude'),
          requested: false,
          stampedMembers: const [],
          current: LaunchSecurityPolicy.fullAccess,
          registry: registry,
          l10n: l10n,
          onSelected: (_) {},
          targetId: 'local',
        ),
        isNull,
      );
    });
  });

  test('the security control hides once the agent offers a mode choice', () {
    expect(showAcpSecurityControl(null), isTrue);
    expect(
      showAcpSecurityControl(
        const AcpModeState(
          currentId: 'a',
          options: [AcpModeOption(id: 'a', name: 'A')],
        ),
      ),
      isTrue,
      reason: 'a single mode is not a choice',
    );
    expect(
      showAcpSecurityControl(
        const AcpModeState(
          currentId: 'a',
          options: [
            AcpModeOption(id: 'a', name: 'A'),
            AcpModeOption(id: 'b', name: 'B'),
          ],
        ),
      ),
      isFalse,
    );
  });

  group('advertisedAcpModes', () {
    const declared = [
      AcpModeDescriptor(id: 'default', nameKey: 'test.modeDefault'),
      AcpModeDescriptor(id: 'plan', nameKey: 'test.modePlan'),
      AcpModeDescriptor(
        id: 'bypassPermissions',
        nameKey: 'test.modeBypass',
        requiresFullAccess: true,
      ),
    ];

    test('an empty advertised list maps to nothing', () {
      expect(
        advertisedAcpModes(
          declared: declared,
          ids: const [],
          fullAccess: true,
        ),
        isEmpty,
      );
    });

    test('an id the package does not know keeps its raw id', () {
      final modes = advertisedAcpModes(
        declared: declared,
        ids: ['auto'],
        fullAccess: false,
      );
      expect(modes.single.id, 'auto');
      expect(modes.single.nameKey, 'auto');
    });

    test('full access gates the modes the adapter hides behind its bypass flag', () {
      expect(
        advertisedAcpModes(
          declared: declared,
          ids: const ['default', 'bypassPermissions'],
          fullAccess: false,
        ).map((mode) => mode.id),
        ['default'],
      );
      expect(
        advertisedAcpModes(
          declared: declared,
          ids: const ['default', 'bypassPermissions'],
          fullAccess: true,
        ).map((mode) => mode.id),
        ['default', 'bypassPermissions'],
      );
    });

    test('keeps the agent reported order', () {
      expect(
        advertisedAcpModes(
          declared: declared,
          ids: const ['plan', 'default'],
          fullAccess: false,
        ).map((mode) => mode.id),
        ['plan', 'default'],
      );
    });
  });

  group('buildSessionAcpComposePermissionControl', () {
    final l10n = AppLocalizationsEn();
    final registry = AgentCatalog.instance;

    test('non-null for personal ACP Claude', () {
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        cli: AgentId('claude'),
        protocol: AgentProtocol.acp,
        acpPermission: LaunchSecurityPolicy.ask,
        createdAt: 1,
      );
      final control = buildSessionAcpComposePermissionControl(
        session: session,
        selectedMemberId: session.sessionId,
        registry: registry,
        l10n: l10n,
        onSelected: (_) {},
      );
      expect(control, isNotNull);
      expect(control!.launchSecurityPolicy, LaunchSecurityPolicy.ask);
      expect(control.askLabel, l10n.acp.permissionAskLabel);
    });

    test('null for personal PTY Claude', () {
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        cli: AgentId('claude'),
        protocol: AgentProtocol.tui,
        createdAt: 1,
      );
      expect(
        buildSessionAcpComposePermissionControl(
          session: session,
          selectedMemberId: session.sessionId,
          registry: registry,
          l10n: l10n,
          onSelected: (_) {},
        ),
        isNull,
      );
    });
  });

  testWidgets(
    'landingAcpPermissionControl rebuilds current after setAcpPermissionDefault',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final cubit = SessionPreferencesCubit(
        cliToolRegistry: AgentCatalog.instance,
        repository: SessionPreferencesRepository(
          await SharedPreferences.getInstance(),
        ),
      );
      await cubit.load();
      addTearDown(cubit.close);

      final l10n = AppLocalizationsEn();
      ComposePermissionControl? latest;
      await tester.pumpWidget(
        AgentCatalogScope(
          registry: AgentCatalog.instance,
          child: BlocProvider<SessionPreferencesCubit>.value(
            value: cubit,
            child: Builder(
              builder: (context) {
                latest = landingAcpPermissionControl(
                  context: context,
                  isPersonal: true,
                  launchCli: const AgentId('gemini'),
                  l10n: l10n,
                  targetId: 'local',
                );
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      expect(latest, isNotNull);
      expect(latest!.launchSecurityPolicy, LaunchSecurityPolicy.fullAccess);

      await cubit.setAcpPermissionDefault(LaunchSecurityPolicy.ask);
      await tester.pump();

      expect(latest!.launchSecurityPolicy, LaunchSecurityPolicy.ask);
    },
  );
}
