import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/l10n_compat.dart';
import 'package:teampilot/services/chat/session/session_continue_overrides_controller.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_text_controller.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/session_continue_overrides.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/cli/preset_resolver.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_file_drop_ingestor.dart';
import 'package:teampilot/services/chat/session/session_continue_overrides_apply.dart';
import 'package:teampilot/widgets/compose/compose_chrome.dart';
import 'package:teampilot/widgets/compose/compose_file_drop_region.dart';
import 'package:teampilot/widgets/compose/compose_menu_chip.dart';
import 'package:teampilot/widgets/compose/compose_model_preset_chip.dart';
import 'package:teampilot/widgets/compose/compose_permission_chip.dart';
import 'package:teampilot/widgets/compose/workspace_compose_card.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../support/in_memory_filesystem.dart';
import '../../support/post_frame_test_harness.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

/// Acceptance coverage for session history continue chrome (design §Acceptance).
void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  const controller = SessionContinueOverridesController();

  CliPreset claudePreset({
    String id = 'preset-b',
    String provider = 'openai',
    String model = 'gpt-4o',
    String effort = 'medium',
  }) {
    return CliPreset(
      id: id,
      name: 'Beta',
      cli: AgentId('claude'),
      provider: provider,
      model: model,
      effort: effort,
      createdAt: 0,
      updatedAt: 0,
    );
  }

  AppSession simpleSession() {
    return AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      folders: const [WorkspaceFolder(path: '/w')],
      cli: AgentId('claude'),
      provider: 'anthropic',
      model: 'claude-sonnet',
      effort: 'high',
      presetId: 'preset-a',
      createdAt: 1,
      updatedAt: 1,
    );
  }

  group('acceptance: continue chrome', () {
    test(
      '1. Simple preset change persists and merge sees new provider/model',
      () async {
        final tmp = await Directory.systemTemp.createTemp(
          'continue_chrome_simple_',
        );
        addTearDown(() => tmp.deleteSync(recursive: true));
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: fakeHomeStorage(),
        );
        final workspace = await repo.createWorkspace([
          const WorkspaceFolder(path: '/w'),
        ]);
        final created = (await repo.createSession(
          workspace.workspaceId,
          cli: const AgentId('claude'),
          provider: 'anthropic',
          model: 'claude-sonnet',
          effort: 'high',
          presetId: 'preset-a',
        )).session;

        final patched = controller.patchPreset(
          session: created,
          preset: claudePreset(),
          lockedCli: const AgentId('claude'),
        );
        expect(patched, isNotNull);
        await controller.persistPreset(repo: repo, patched: patched!);

        final disk = (await repo.loadSessions()).single;
        expect(disk.presetId, 'preset-b');
        expect(disk.provider, 'openai');
        expect(disk.model, 'gpt-4o');

        // Simple connect: identity → plan.member → finalize overrides.
        const packMember = TeamMemberConfig(
          id: 's1',
          name: 'Simple',
          cli: AgentId('codex'),
          provider: 'pack-provider',
          model: 'pack-model',
        );
        final base = disk.simpleIdentity.applyToMember(packMember);
        final merged = applySessionContinueOverrides(
          baseMember: base,
          session: disk,
          memberId: disk.sessionId,
          isSimple: true,
        );

        expect(merged.cli, const AgentId('claude'));
        expect(merged.provider, 'openai');
        expect(merged.model, 'gpt-4o');
        expect(merged.effort, 'medium');
      },
    );

    test('2. Team member override does not mutate team template', () {
      const templateMember = TeamMemberConfig(
        id: 'builder-0',
        name: 'Builder',
        cli: AgentId('claude'),
        provider: 'template-provider',
        model: 'template-model',
      );
      final team = TeamProfile(
        id: 'team-1',
        name: 'Team',
        cli: AgentId('claude'),
        members: const [templateMember],
      );
      final session = simpleSession().copyWith(
        sessionTeam: 'team-1',
        members: const [],
      );

      final patched = controller.patchPreset(
        session: session,
        preset: claudePreset(),
        memberId: 'builder-0',
        lockedCli: const AgentId('claude'),
      );
      expect(patched, isNotNull);

      // Template object identity + fields unchanged.
      expect(identical(team.members.single, templateMember), isTrue);
      expect(team.members.single.provider, 'template-provider');
      expect(team.members.single.model, 'template-model');
      expect(
        patched!.continueOverrides.memberOverrides['builder-0']?.provider,
        'openai',
      );

      final merged = applySessionContinueOverrides(
        baseMember: templateMember,
        session: patched,
        memberId: 'builder-0',
        isSimple: false,
      );
      expect(merged.provider, 'openai');
      expect(merged.model, 'gpt-4o');
      expect(templateMember.provider, 'template-provider');
    });

    test('4. Cross-CLI preset rejected (no write)', () async {
      final tmp = await Directory.systemTemp.createTemp(
        'continue_chrome_xcli_',
      );
      addTearDown(() => tmp.deleteSync(recursive: true));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );
      final workspace = await repo.createWorkspace([
        const WorkspaceFolder(path: '/w'),
      ]);
      final created = (await repo.createSession(
        workspace.workspaceId,
        cli: const AgentId('claude'),
        presetId: 'preset-a',
        provider: 'anthropic',
        model: 'claude-sonnet',
      )).session;

      final patched = controller.patchPreset(
        session: created,
        preset: claudePreset().copyWith(cli: AgentId('codex')),
        lockedCli: const AgentId('claude'),
      );
      expect(patched, isNull);

      final disk = (await repo.loadSessions()).single;
      expect(disk.presetId, 'preset-a');
      expect(disk.provider, 'anthropic');
      expect(disk.model, 'claude-sonnet');
    });

    test('4b. Team lockedCli prefers binding.cli over live Cursor profile', () {
      final liveTeam = TeamProfile(
        id: 't1',
        name: 'Team',
        cli: AgentId('cursor'),
        members: [
          TeamMemberConfig(
            id: 'team-lead',
            name: 'Lead',
            cli: AgentId('cursor'),
          ),
        ],
      );
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        sessionTeam: 't1',
        members: [
          SessionMemberBinding(
            rosterMemberId: 'team-lead',
            taskId: 'task',
            cli: AgentId('claude'),
          ),
        ],
        createdAt: 1,
      );
      final lockedCli = sessionMemberLaunchCli(
        session: session,
        team: liveTeam,
        member: liveTeam.members.first,
      );
      expect(lockedCli, const AgentId('claude'));

      final presets = [
        claudePreset(id: 'claude-p'),
        claudePreset(id: 'cursor-p').copyWith(cli: AgentId('cursor')),
      ];
      expect(presetsForCli(presets, lockedCli).map((p) => p.id), ['claude-p']);
    });

    test('6. Member switch uses that member’s override map entry', () {
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        sessionTeam: 'team-1',
        createdAt: 1,
        continueOverrides: const SessionContinueOverrides(
          memberOverrides: {
            'builder-0': SessionMemberContinueOverride(
              presetId: 'preset-builder',
              provider: 'openai',
              model: 'gpt-4o',
            ),
            'reviewer-0': SessionMemberContinueOverride(
              presetId: 'preset-reviewer',
              provider: 'anthropic',
              model: 'claude-opus',
            ),
          },
        ),
      );
      const builder = TeamMemberConfig(
        id: 'builder-0',
        name: 'Builder',
        cli: AgentId('claude'),
        provider: 'template',
        model: 'template-m',
      );
      const reviewer = TeamMemberConfig(
        id: 'reviewer-0',
        name: 'Reviewer',
        cli: AgentId('claude'),
        provider: 'template',
        model: 'template-m',
      );

      final builderMerged = applySessionContinueOverrides(
        baseMember: builder,
        session: session,
        memberId: 'builder-0',
        isSimple: false,
      );
      final reviewerMerged = applySessionContinueOverrides(
        baseMember: reviewer,
        session: session,
        memberId: 'reviewer-0',
        isSimple: false,
      );

      expect(builderMerged.provider, 'openai');
      expect(builderMerged.model, 'gpt-4o');

      expect(reviewerMerged.provider, 'anthropic');
      expect(reviewerMerged.model, 'claude-opus');

      // Chip selection ids follow the selected member's override entry.
      expect(
        session.continueOverrides.memberOverrides['builder-0']?.presetId,
        'preset-builder',
      );
      expect(
        session.continueOverrides.memberOverrides['reviewer-0']?.presetId,
        'preset-reviewer',
      );
    });
  });

  group('acceptance: cubit persist path', () {
    setUp(setUpTestAppStorage);
    tearDown(tearDownTestAppStorage);

    test('ChatCubit Simple preset round-trip feeds merge', () async {
      final tmp = await Directory.systemTemp.createTemp(
        'continue_chrome_cubit_',
      );
      addTearDown(() async => deleteTempDirBestEffort(tmp));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: buildTestHomeStorage(),
      );
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        storage: buildTestHomeStorage(),
        automationRepository: testAutomationRepository(),
        sessionRepository: repo,
      );
      addTearDown(cubit.close);

      final workspace = await repo.createWorkspace([
        const WorkspaceFolder(path: '/w'),
      ]);
      final session = (await repo.createSession(
        workspace.workspaceId,
        cli: const AgentId('claude'),
        provider: 'anthropic',
        model: 'claude-sonnet',
        presetId: 'preset-a',
      )).session;
      await cubit.loadWorkspaceData(repo);

      expect(
        await cubit.setSessionContinuePreset(
          sessionId: session.sessionId,
          preset: claudePreset(),
          lockedCli: const AgentId('claude'),
        ),
        isTrue,
      );

      final live = cubit.state.sessions.single;
      const packMember = TeamMemberConfig(
        id: 'x',
        name: 'Simple',
        cli: AgentId('claude'),
      );
      final merged = applySessionContinueOverrides(
        baseMember: live.simpleIdentity.applyToMember(packMember),
        session: live,
        memberId: live.sessionId,
        isSimple: true,
      );
      expect(merged.provider, 'openai');
      expect(merged.model, 'gpt-4o');
    });

    test(
      'ChatCubit Simple custom launch round-trip clears preset and feeds merge',
      () async {
        final tmp = await Directory.systemTemp.createTemp(
          'continue_chrome_custom_',
        );
        addTearDown(() async => deleteTempDirBestEffort(tmp));
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: buildTestHomeStorage(),
        );
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          storage: buildTestHomeStorage(),
          automationRepository: testAutomationRepository(),
          sessionRepository: repo,
        );
        addTearDown(cubit.close);

        final workspace = await repo.createWorkspace([
          const WorkspaceFolder(path: '/w'),
        ]);
        final session = (await repo.createSession(
          workspace.workspaceId,
          cli: const AgentId('claude'),
          provider: 'anthropic',
          model: 'claude-sonnet',
          effort: 'high',
          presetId: 'preset-a',
        )).session;
        await cubit.loadWorkspaceData(repo);

        expect(
          await cubit.setSessionContinueCustom(
            sessionId: session.sessionId,
            provider: 'openai',
            model: 'gpt-4o',
            effort: 'medium',
          ),
          isTrue,
        );

        final live = cubit.state.sessions.single;
        expect(live.presetId, isEmpty);
        expect(live.provider, 'openai');
        expect(live.model, 'gpt-4o');
        expect(live.effort, 'medium');

        const packMember = TeamMemberConfig(
          id: 'x',
          name: 'Simple',
          cli: AgentId('claude'),
        );
        final merged = applySessionContinueOverrides(
          baseMember: live.simpleIdentity.applyToMember(packMember),
          session: live,
          memberId: live.sessionId,
          isSimple: true,
        );
        expect(merged.provider, 'openai');
        expect(merged.model, 'gpt-4o');
        expect(merged.effort, 'medium');
      },
    );
  });

  group('acceptance: continue chrome widgets', () {
    testWidgets(
      'WorkspaceComposeCard bound chrome shows continue chips + drop; no project/mode chrome',
      (tester) async {
        final textController = ComposeTextController();
        final focusNode = FocusNode();
        addTearDown(textController.dispose);
        addTearDown(focusNode.dispose);

        await tester.pumpWidget(
          RepositoryProvider<HomeStorage>.value(
            value: testHomeStorage,
            child: MaterialApp(
              localizationsDelegates: appLocalizationsDelegates,
              supportedLocales: appLocalizationsSupportedLocales,
              home: Scaffold(
                body: WorkspaceComposeCard(
                  controller: textController,
                  focusNode: focusNode,
                  hint: 'Continue',
                  canSubmit: false,
                  onSubmit: () {},
                  onChanged: (_) {},
                  chrome: BoundComposeChrome(
                    identityLabel: 'My Team',
                    modelPresetLabel: 'Beta',
                    modelCascadeSpecs: buildComposeModelCascadeMenuSpecs(
                      presets: [claudePreset()],
                      selectedPresetId: 'preset-b',
                      emptyHintLabel: 'No presets',
                      emptyProvidersLabel: 'No providers configured',
                      presetsLabel: 'Presets',
                      defaultEffortLabel: 'Default',
                      customModelIdLabel: 'Custom model ID…',
                      noModelsLabel: 'No model catalog',
                      savePresetLabel: 'Save as preset',
                      managePresetsLabel: 'Manage',
                      cliGroups: const [],
                      groupByCli: false,
                    ),
                    onModelCascadeSelected: (_) {},
                  ),
                  dropTarget: ComposeFileDropIngestor(
                    workspaceRoot: '/tmp',
                    usesPosixPaths: false,
                    onInsertReferences: (_) {},
                  ),
                  attachTooltip: 'Attach',
                  voiceTooltip: 'Voice',
                  voiceCancelTooltip: 'Cancel',
                  voiceStopTooltip: 'Stop',
                  isVoiceListening: false,
                  voiceElapsed: Duration.zero,
                  voiceSoundLevel: 0,
                  onAttach: () {},
                  onVoice: () {},
                  onVoiceCancel: () {},
                  onVoiceStop: () {},
                  workspaceRoot: '/tmp',
                  skills: const [],
                  plugins: const [],
                  slashBundle: const ConfigBundle(),
                  deferFieldMount: false,
                ),
              ),
            ),
          ),
        );

        expect(find.byType(WorkspaceComposeCard), findsOneWidget);
        expect(find.byType(ComposeFileDropRegion), findsOneWidget);
        expect(find.widgetWithText(ComposeMenuChip, 'Beta'), findsOneWidget);
        expect(find.byType(ComposePermissionChip), findsNothing);
        expect(find.text('My Team'), findsOneWidget);
        expect(find.text('Beta'), findsOneWidget);
        expect(find.text('Full access'), findsNothing);

        // Landing session-fixed chrome must stay absent on review compose.
        expect(find.text('Project'), findsNothing);
        expect(find.text('Worktree'), findsNothing);
        expect(find.text('Simple'), findsNothing);
        expect(find.text('Team'), findsNothing);
        expect(find.textContaining('Mode'), findsNothing);
      },
    );
  });
}
