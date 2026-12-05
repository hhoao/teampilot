import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/automation_cubit.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/cli_presets_cubit.dart';
import 'package:teampilot/cubits/expert_hub_cubit.dart';
import 'package:teampilot/cubits/launch_profile_cubit.dart';
import 'package:teampilot/cubits/session_preferences_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/automation.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/pages/automations/automation_editor_dialog.dart';
import 'package:teampilot/pages/automations/automation_editor_form_body.dart';
import 'package:teampilot/pages/automations/automation_schedule_picker.dart';
import 'package:teampilot/widgets/cli/cli_preset_dropdown_field.dart';
import 'package:teampilot/services/automation/automation_schedule_defaults.dart';
import 'package:teampilot/repositories/cli_presets_repository.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/services/expert_hub/composite_expert_hub_source.dart';
import 'package:teampilot/services/expert_hub/expert_hub_source.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/services/expert_hub/local_expert_store.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';

import '../../support/automation_test_fixtures.dart';
import '../../support/desktop_app_harness.dart';
import '../../support/in_memory_filesystem.dart';
import '../../support/post_frame_test_harness.dart';
import '../../support/stub_member_roster_service.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

const _testPresetId = 'preset-test';

class _FakeExpertHubSource extends CompositeExpertHubSource {
  _FakeExpertHubSource()
    : super(
        builtIns: const [],
        registry: _EmptyRegistry(),
        localStore: LocalExpertStore(
          fs: InMemoryFilesystem(),
          dirOverride: AppPaths('/tp').memberHubLocalTemplatesDir,
        ),
      );

  @override
  Future<List<DiscoverableMember>> fetchMembers({
    bool forceRefresh = false,
  }) async => const [];
}

class _EmptyRegistry implements ExpertHubSource {
  @override
  Future<List<DiscoverableMember>> fetchMembers({bool forceRefresh = false}) =>
      Future.value(const []);

  @override
  Future<List<String>> categories({bool forceRefresh = false}) =>
      Future.value(const []);
}

ChatCubit _chatCubitWithWorkspace() {
  final cubit = testChatCubit(executableResolver: () => 'claude');
  cubit.applyState(
    ChatState(
      workspaces: [
        Workspace(
          workspaceId: 'ws1',
          folders: [WorkspaceFolder(path: '/repo')],
          createdAt: 1,
        ),
      ],
    ),
  );
  return cubit;
}

ChatCubit _chatCubitWithSessions(List<AppSession> sessions) {
  final cubit = testChatCubit(executableResolver: () => 'claude');
  cubit.applyState(
    ChatState(
      workspaces: [
        Workspace(
          workspaceId: 'ws1',
          folders: [WorkspaceFolder(path: '/repo')],
          createdAt: 1,
        ),
      ],
      sessions: sessions,
    ),
  );
  return cubit;
}

AppSession _simpleSession(
  String id, {
  required AgentId cli,
  String display = 'Session',
}) => AppSession(
  sessionId: id,
  workspaceId: 'ws1',
  display: display,
  cli: cli,
  createdAt: 1,
);

CliPresetsCubit _cliPresetsCubitWithTwoClis() {
  final cubit = CliPresetsCubit(
    repository: CliPresetsRepository(
      fs: InMemoryFilesystem(),
      presetsPath: '/cli-presets.json',
    ),
  );
  cubit.emit(
    CliPresetsState(
      status: CliPresetsLoadStatus.ready,
      presets: [
        CliPreset(
          id: 'p-claude',
          name: 'Claude preset',
          cli: AgentId('claude'),
          provider: 'anthropic',
          model: 'sonnet',
          createdAt: 1,
          updatedAt: 1,
        ),
        CliPreset(
          id: 'p-codex',
          name: 'Codex preset',
          cli: AgentId('codex'),
          provider: 'openai',
          model: 'o3',
          createdAt: 1,
          updatedAt: 1,
        ),
      ],
    ),
  );
  return cubit;
}

Automation _boundAutomation({
  required String presetId,
  required String sessionId,
  bool isPersonal = true,
  String? teamId,
}) => sampleAutomation(
  id: 'edit-bound',
  workspaceId: 'ws1',
  isPersonal: isPersonal,
  presetId: presetId,
  teamId: teamId,
).copyWith(reuseSession: true, sessionId: sessionId);

CliPresetsCubit _cliPresetsCubitWithPreset() {
  final cubit = CliPresetsCubit(
    repository: CliPresetsRepository(
      fs: InMemoryFilesystem(),
      presetsPath: '/cli-presets.json',
    ),
  );
  cubit.emit(
    CliPresetsState(
      status: CliPresetsLoadStatus.ready,
      presets: [
        CliPreset(
          id: _testPresetId,
          name: 'Default',
          cli: AgentId('claude'),
          provider: 'anthropic',
          model: 'claude-sonnet',
          createdAt: 1,
          updatedAt: 1,
        ),
      ],
    ),
  );
  return cubit;
}

LaunchProfileCubit _emptyLaunchProfileCubit() {
  final cubit = LaunchProfileCubit(
    cliToolRegistry: AgentCatalog.instance,
    storage: testHomeStorage,
    repository: testLaunchProfileRepository(
      Directory.systemTemp.createTempSync('automation_editor_empty_'),
    ),
    sessionRepository: SessionRepository(
      registry: AgentCatalog.instance,
      storage: testHomeStorage,
    ),
    executableResolver: () => 'claude',
  );
  cubit.applyState(const LaunchProfileState(isLoading: false));
  return cubit;
}

LaunchProfileCubit _teamLaunchProfileCubit() {
  final cubit = LaunchProfileCubit(
    cliToolRegistry: AgentCatalog.instance,
    storage: testHomeStorage,
    repository: testLaunchProfileRepository(
      Directory.systemTemp.createTempSync('automation_editor_team_'),
    ),
    sessionRepository: SessionRepository(
      registry: AgentCatalog.instance,
      storage: testHomeStorage,
    ),
    executableResolver: () => 'claude',
  );
  cubit.applyState(
    const LaunchProfileState(
      isLoading: false,
      identities: [
        TeamProfile(
          id: 'team-1',
          name: 'Team',
          members: [
            TeamMemberConfig(id: 'team-lead', name: 'Lead'),
            TeamMemberConfig(id: 'worker', name: 'Worker'),
          ],
        ),
      ],
      selectedTeamId: 'team-1',
    ),
  );
  return cubit;
}

ExpertHubCubit _expertHubCubit() => ExpertHubCubit(
  source: _FakeExpertHubSource(),
  loadFavorites: () async => const {},
  saveFavoriteToggle: (_) async => true,
  memberRosterService: stubMemberRosterService(),
  launchProfiles: () => throw UnimplementedError('not used'),
);

Widget _host({
  required AutomationCubit cubit,
  required Widget child,
  LaunchProfileCubit? launchProfileCubit,
  CliPresetsCubit? cliPresetsCubit,
  ExpertHubCubit? expertHubCubit,
  ChatCubit? chatCubit,
  SessionPreferencesCubit? sessionPreferencesCubit,
}) {
  final resolvedChat = chatCubit ?? _chatCubitWithWorkspace();
  final providers = <BlocProvider>[
    BlocProvider<AutomationCubit>.value(value: cubit),
    BlocProvider<ChatCubit>.value(value: resolvedChat),
    BlocProvider<ExpertHubCubit>.value(
      value: expertHubCubit ?? _expertHubCubit(),
    ),
    BlocProvider<LaunchProfileCubit>.value(
      value: launchProfileCubit ?? _emptyLaunchProfileCubit(),
    ),
  ];
  if (sessionPreferencesCubit != null) {
    providers.add(
      BlocProvider<SessionPreferencesCubit>.value(
        value: sessionPreferencesCubit,
      ),
    );
  }
  if (cliPresetsCubit != null) {
    providers.add(BlocProvider<CliPresetsCubit>.value(value: cliPresetsCubit));
  }

  return MaterialApp(
    builder: (context, child) =>
        AgentCatalogScope(registry: AgentCatalog.instance, child: child!),
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    home: Scaffold(
      body: MultiBlocProvider(
        providers: providers,
        child: AgentCatalogScope(registry: AgentCatalog.instance, child: child),
      ),
    ),
  );
}

/// Pins "now" to noon of the current day.
///
/// The expired-once tests move the picker to 23:59. Using the wall clock makes
/// "now - 2h" land on yesterday just after midnight, so the edited target would
/// still be in the past and the save would abort.
DateTime _pinnedNoon() {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day, 12);
}

void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  testWidgets('scheduled message editor shows core fields only', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    addTearDown(setup.cubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          child: AutomationEditorDialog(
            kind: AutomationEditorKind.scheduledMessage,
            workspaceId: 'ws1',
            sessionId: 'sess-1',
            defaultName: 'Daily ping',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final l10n = tester.element(find.byType(AutomationEditorDialog)).l10n;

    expect(find.text(l10n.automations.compactTitle), findsOneWidget);
    expect(find.text(l10n.automations.name), findsOneWidget);
    expect(find.text(l10n.automations.message), findsOneWidget);
    expect(find.text(l10n.automations.enabled), findsOneWidget);
    expect(find.text(l10n.presetPickerTitle), findsNothing);
    expect(find.text(l10n.automations.targetMember), findsNothing);
    expect(find.text(l10n.automations.launchMode), findsNothing);
    expect(find.text(l10n.automations.sessionTitle), findsNothing);
  });

  testWidgets('simple launch prompt shows landing-aligned fields', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    final chatCubit = _chatCubitWithWorkspace();
    final cliPresetsCubit = _cliPresetsCubitWithPreset();
    final sessionPreferencesCubit = (await tester.runAsync(
      testSessionPreferencesCubit,
    ))!;
    addTearDown(setup.cubit.close);
    addTearDown(chatCubit.close);
    addTearDown(cliPresetsCubit.close);
    addTearDown(sessionPreferencesCubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          chatCubit: chatCubit,
          cliPresetsCubit: cliPresetsCubit,
          sessionPreferencesCubit: sessionPreferencesCubit,
          child: const AutomationEditorDialog(workspaceId: 'ws1'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final l10n = tester.element(find.byType(AutomationEditorDialog)).l10n;

    expect(find.text(l10n.automations.createTitle), findsOneWidget);
    expect(find.text(l10n.automations.launchMode), findsOneWidget);
    expect(find.text(l10n.presetPickerTitle), findsOneWidget);
    expect(find.text(l10n.hub.publishKindExpert), findsOneWidget);
    expect(find.byType(TpSelect<LaunchSecurityPolicy>), findsNothing);
    expect(find.byKey(const ValueKey('launchSecurityPolicy')), findsNothing);
    expect(find.text(l10n.automations.targetMember), findsNothing);
    expect(find.text(l10n.automations.sessionTitle), findsOneWidget);
    expect(find.text(l10n.automations.sessionTitleHint), findsOneWidget);
  });

  testWidgets('team launch prompt shows team member picker', (tester) async {
    final setup = testAutomationSetup();
    final chatCubit = _chatCubitWithWorkspace();
    final launchProfileCubit = _teamLaunchProfileCubit();
    addTearDown(setup.cubit.close);
    addTearDown(chatCubit.close);
    addTearDown(launchProfileCubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          chatCubit: chatCubit,
          launchProfileCubit: launchProfileCubit,
          child: AutomationEditorDialog(
            workspaceId: 'ws1',
            initial: sampleAutomation(
              id: 'edit-team',
              workspaceId: 'ws1',
              isPersonal: false,
              teamId: 'team-1',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final l10n = tester.element(find.byType(AutomationEditorDialog)).l10n;

    expect(find.text(l10n.automations.editTitle), findsOneWidget);
    expect(find.text(l10n.automations.targetMember), findsOneWidget);
    expect(find.text('Lead'), findsOneWidget);
    expect(find.text(l10n.presetPickerTitle), findsNothing);
    expect(find.text(l10n.hub.publishKindExpert), findsNothing);
  });

  testWidgets(
    'automation editor omits launch security for existing automation',
    (tester) async {
      final setup = testAutomationSetup();
      final chatCubit = _chatCubitWithWorkspace();
      final cliPresetsCubit = _cliPresetsCubitWithPreset();
      final sessionPreferencesCubit = (await tester.runAsync(
        testSessionPreferencesCubit,
      ))!;
      addTearDown(setup.cubit.close);
      addTearDown(chatCubit.close);
      addTearDown(cliPresetsCubit.close);
      addTearDown(sessionPreferencesCubit.close);

      await tester.pumpWidget(
        RepositoryProvider<HomeStorage>.value(
          value: testHomeStorage,
          child: _host(
            cubit: setup.cubit,
            chatCubit: chatCubit,
            cliPresetsCubit: cliPresetsCubit,
            sessionPreferencesCubit: sessionPreferencesCubit,
            child: AutomationEditorDialog(
              workspaceId: 'ws1',
              initial: sampleAutomation(
                id: 'intermediate-policy',
                workspaceId: 'ws1',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.byKey(const ValueKey('permissions-never-fullAccess-bypass')),
        findsNothing,
      );
    },
  );

  testWidgets('scheduled message editor pre-fills session defaults', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    addTearDown(setup.cubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          child: AutomationEditorDialog(
            kind: AutomationEditorKind.scheduledMessage,
            workspaceId: 'ws1',
            sessionId: 'sess-1',
            defaultName: 'Daily ping',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final nameField = tester.widget<TextField>(find.byType(TextField).first);
    expect(nameField.controller?.text, 'Daily ping');
  });

  testWidgets('empty message save shows TpForm field validation', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    addTearDown(setup.cubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          child: AutomationEditorDialog(
            kind: AutomationEditorKind.scheduledMessage,
            workspaceId: 'ws1',
            sessionId: 'sess-1',
            defaultName: 'Daily ping',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final l10n = tester.element(find.byType(AutomationEditorDialog)).l10n;

    expect(find.byType(TpForm), findsOneWidget);

    await tester.tap(find.text(l10n.save));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text(l10n.automations.validationRequired), findsWidgets);
    expect(setup.cubit.state.automations, isEmpty);
  });

  testWidgets('create dialog defaults to once mode and hides run limit', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    addTearDown(setup.cubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          child: AutomationEditorDialog(
            kind: AutomationEditorKind.scheduledMessage,
            workspaceId: 'ws1',
            sessionId: 'sess-1',
            defaultName: 'Daily ping',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final l10n = tester.element(find.byType(AutomationEditorDialog)).l10n;

    final modeSelect = tester.widget<TpSelect<AutomationScheduleMode>>(
      find.byType(TpSelect<AutomationScheduleMode>),
    );
    expect(modeSelect.initialItem, AutomationScheduleMode.once);
    expect(find.byType(TpDatePicker), findsOneWidget);
    expect(find.byType(TpTimePicker), findsOneWidget);
    expect(find.text(l10n.automations.maxRunCount), findsNothing);
  });

  testWidgets(
    'saving a once draft stores runAtMs with an implicit limit of 1',
    (tester) async {
      final setup = testAutomationSetup();
      addTearDown(setup.cubit.close);

      await tester.pumpWidget(
        RepositoryProvider<HomeStorage>.value(
          value: testHomeStorage,
          child: _host(
            cubit: setup.cubit,
            child: AutomationEditorDialog(
              kind: AutomationEditorKind.scheduledMessage,
              workspaceId: 'ws1',
              sessionId: 'sess-1',
              defaultName: 'Daily ping',
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.enterText(find.byType(TextField).first, 'hello');
      await tester.enterText(find.byType(TpTextarea), 'ping');
      await tester.pump();

      await tester.runAsync(() async {
        await tester.tap(find.text(l10nOfDialog(tester).save));
        await pumpUntilClosed(tester);
      });

      expect(setup.cubit.state.automations, hasLength(1));
      final saved = setup.cubit.state.automations.single;
      expect(saved.preset, AutomationSchedulePreset.once);
      expect(saved.runAtMs, isNotNull);
      expect(
        saved.runAtMs!,
        greaterThan(DateTime.now().millisecondsSinceEpoch),
      );
      expect(saved.maxRunCount, 1);
      expect(saved.dtstartMs, saved.runAtMs);
      expect(saved.enabled, isTrue);
      expect(saved.nextRunAtMs, saved.runAtMs);
    },
  );

  testWidgets('countdown save composes now plus the delay', (tester) async {
    final setup = testAutomationSetup();
    addTearDown(setup.cubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          child: AutomationEditorDialog(
            kind: AutomationEditorKind.scheduledMessage,
            workspaceId: 'ws1',
            sessionId: 'sess-1',
            defaultName: 'Daily ping',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final l10n = l10nOfDialog(tester);

    await tester.enterText(find.byType(TextField).first, 'hello');
    await tester.enterText(find.byType(TpTextarea), 'ping');
    await selectScheduleModeInDialog(
      tester,
      l10n,
      AutomationScheduleMode.countdown,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final before = DateTime.now();
    await tester.runAsync(() async {
      await tester.tap(find.text(l10n.save));
      await pumpUntilClosed(tester);
    });
    final after = DateTime.now();

    expect(setup.cubit.state.automations, hasLength(1));
    final saved = setup.cubit.state.automations.single;
    expect(saved.preset, AutomationSchedulePreset.once);
    expect(saved.maxRunCount, 1);
    expect(saved.dtstartMs, saved.runAtMs);
    // Default chip is 15 minutes; the saved target must land between the
    // pre-save and post-save wall clocks plus the delay.
    expect(
      saved.runAtMs,
      inInclusiveRange(
        before.add(const Duration(minutes: 15)).millisecondsSinceEpoch,
        after.add(const Duration(minutes: 15)).millisecondsSinceEpoch,
      ),
    );
  });

  testWidgets('run limit field shows for recurring and stays hidden for once', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    addTearDown(setup.cubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          child: AutomationEditorDialog(
            kind: AutomationEditorKind.scheduledMessage,
            workspaceId: 'ws1',
            sessionId: 'sess-1',
            defaultName: 'Daily ping',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final l10n = l10nOfDialog(tester);
    expect(find.text(l10n.automations.maxRunCount), findsNothing);

    await selectScheduleModeInDialog(
      tester,
      l10n,
      AutomationScheduleMode.recurring,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text(l10n.automations.maxRunCount), findsOneWidget);
  });

  testWidgets('saving an expired once automation unchanged is rejected', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    await tester.runAsync(() async {
      await setup.cubit.loadForWorkspace('ws1');
      // Seed through the cubit so the fixture matches real app state: an
      // expired once schedule is disabled on save (Task 4 semantics).
      await setup.cubit.save(
        sampleAutomation(
          id: 'expired',
          workspaceId: 'ws1',
          sessionId: 'sess-1',
          preset: AutomationSchedulePreset.once,
          runAtMs: DateTime.now()
              .subtract(const Duration(hours: 2))
              .millisecondsSinceEpoch,
        ),
      );
    });
    addTearDown(setup.cubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          child: AutomationEditorDialog(
            kind: AutomationEditorKind.scheduledMessage,
            workspaceId: 'ws1',
            sessionId: 'sess-1',
            initial: setup.cubit.state.automations
                .where((a) => a.id == 'expired')
                .first,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final l10n = l10nOfDialog(tester);

    await tester.enterText(find.byType(TpTextarea), 'ping');
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.text(l10n.save));
      await drainPendingAsyncWork();
    });
    await tester.pump();

    // Unchanged expired target: the stored ms round-trips, the save is
    // rejected, and the dialog stays open on the once time field.
    expect(find.text(l10n.automations.schedulePastTime), findsOneWidget);
    expect(
      setup.cubit.state.automations.where((a) => a.id == 'expired').single,
      isA<Automation>()
          .having((a) => a.enabled, 'enabled', false)
          .having((a) => a.message, 'message', 'hello'),
    );
  });

  testWidgets('changing the time on an expired once automation re-runs it', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    final clock = _pinnedNoon();
    final initialRunAt = clock
        .subtract(const Duration(hours: 2))
        .millisecondsSinceEpoch;
    await tester.runAsync(() async {
      await setup.cubit.loadForWorkspace('ws1');
      // Seed through the cubit for real app state: expired once, disabled,
      // with a run already counted against it.
      await setup.cubit.save(
        sampleAutomation(
          id: 'expired-rerun',
          workspaceId: 'ws1',
          sessionId: 'sess-1',
          preset: AutomationSchedulePreset.once,
          runAtMs: initialRunAt,
        ).copyWith(runCount: 1),
      );
      await setup.cubit.toggleEnabled('ws1', 'expired-rerun');
    });
    addTearDown(setup.cubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          child: AutomationEditorDialog(
            kind: AutomationEditorKind.scheduledMessage,
            workspaceId: 'ws1',
            sessionId: 'sess-1',
            now: () => clock,
            initial: setup.cubit.state.automations
                .where((a) => a.id == 'expired-rerun')
                .first,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final l10n = l10nOfDialog(tester);

    // Re-arm the automation in the UI: move the target well into the future
    // first (23:59 today; the wall clock is at least two hours before that
    // because the stored target was now-2h). The run-limit lock applies to
    // the unchanged expired target, so the enabled switch only becomes
    // operable once the schedule is re-armed; flip it back on afterwards.
    await tester.enterText(find.byKey(const Key('tp-time-picker-hour')), '23');
    await tester.enterText(
      find.byKey(const Key('tp-time-picker-minute')),
      '59',
    );
    await tester.pump();
    final enabledSwitch = find.byType(Switch).first;
    expect(tester.widget<Switch>(enabledSwitch).onChanged, isNotNull);
    await tapEnabledSwitch(tester);

    await tester.runAsync(() async {
      await tester.tap(find.text(l10n.save));
      await pumpUntilClosed(tester);
    });

    final saved = setup.cubit.state.automations
        .where((a) => a.id == 'expired-rerun')
        .single;
    expect(saved.runAtMs, isNot(initialRunAt));
    expect(saved.runAtMs, greaterThan(clock.millisecondsSinceEpoch));
    // Time changed on a once schedule → runCount resets so it can fire again.
    expect(saved.runCount, 0);
    expect(saved.enabled, isTrue);
    expect(saved.maxRunCount, 1);
  });

  testWidgets(
    're-arming a fired once automation with an implicit run limit re-enables it',
    (tester) async {
      final setup = testAutomationSetup();
      final clock = _pinnedNoon();
      final initialRunAt = clock
          .subtract(const Duration(hours: 2))
          .millisecondsSinceEpoch;
      await tester.runAsync(() async {
        await setup.cubit.loadForWorkspace('ws1');
        // Seed through the cubit for real app state: the automation already
        // fired, so it carries maxRunCount 1 with runCount 1 and was disabled
        // by the run-limit rule on save.
        await setup.cubit.save(
          sampleAutomation(
            id: 'fired-limit',
            workspaceId: 'ws1',
            sessionId: 'sess-1',
            preset: AutomationSchedulePreset.once,
            runAtMs: initialRunAt,
          ).copyWith(maxRunCount: 1, runCount: 1, enabled: false),
        );
      });
      addTearDown(setup.cubit.close);

      await tester.pumpWidget(
        RepositoryProvider<HomeStorage>.value(
          value: testHomeStorage,
          child: _host(
            cubit: setup.cubit,
            child: AutomationEditorDialog(
              kind: AutomationEditorKind.scheduledMessage,
              workspaceId: 'ws1',
              sessionId: 'sess-1',
              now: () => clock,
              initial: setup.cubit.state.automations
                  .where((a) => a.id == 'fired-limit')
                  .first,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final l10n = l10nOfDialog(tester);

      // The enabled switch is locked while the unchanged target is expired,
      // and must become operable once the schedule is re-armed: the run
      // limit applies to the runCount the automation will save with, and
      // changing the target zeroes it.
      await tester.enterText(
        find.byKey(const Key('tp-time-picker-hour')),
        '23',
      );
      await tester.enterText(
        find.byKey(const Key('tp-time-picker-minute')),
        '59',
      );
      await tester.pump();
      final enabledSwitch = find.byType(Switch).first;
      expect(tester.widget<Switch>(enabledSwitch).onChanged, isNotNull);
      await tapEnabledSwitch(tester);

      await tester.runAsync(() async {
        await tester.tap(find.text(l10n.save));
        await pumpUntilClosed(tester);
      });

      final saved = setup.cubit.state.automations
          .where((a) => a.id == 'fired-limit')
          .single;
      expect(saved.preset, AutomationSchedulePreset.once);
      expect(saved.runAtMs, isNot(initialRunAt));
      expect(saved.runAtMs, greaterThan(clock.millisecondsSinceEpoch));
      expect(saved.maxRunCount, 1);
      expect(saved.runCount, 0);
      expect(saved.enabled, isTrue);
    },
  );

  testWidgets(
    'converting a fired recurring automation to once resets its run count',
    (tester) async {
      final setup = testAutomationSetup();
      await tester.runAsync(() async {
        await setup.cubit.loadForWorkspace('ws1');
        // Seed through the cubit for real app state: a daily automation that
        // already accumulated runs. Its timezone is the device zone so the
        // once slot the picker seeds (now + 15 minutes) composes into the
        // future whatever the host offset is.
        await setup.cubit.save(
          sampleAutomation(
            id: 'recurring-to-once',
            workspaceId: 'ws1',
            sessionId: 'sess-1',
          ).copyWith(runCount: 3, timezone: resolveDeviceTimezoneIdentifier()),
        );
      });
      addTearDown(setup.cubit.close);

      await tester.pumpWidget(
        RepositoryProvider<HomeStorage>.value(
          value: testHomeStorage,
          child: _host(
            cubit: setup.cubit,
            child: AutomationEditorDialog(
              kind: AutomationEditorKind.scheduledMessage,
              workspaceId: 'ws1',
              sessionId: 'sess-1',
              initial: setup.cubit.state.automations
                  .where((a) => a.id == 'recurring-to-once')
                  .first,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final l10n = l10nOfDialog(tester);

      await selectScheduleModeInDialog(
        tester,
        l10n,
        AutomationScheduleMode.once,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.enterText(find.byType(TextField).first, 'hello');
      await tester.enterText(find.byType(TpTextarea), 'ping');
      await tester.pump();

      await tester.runAsync(() async {
        await tester.tap(find.text(l10n.save));
        await pumpUntilClosed(tester);
      });

      final saved = setup.cubit.state.automations
          .where((a) => a.id == 'recurring-to-once')
          .single;
      expect(saved.preset, AutomationSchedulePreset.once);
      expect(saved.runAtMs, isNotNull);
      expect(
        saved.runAtMs!,
        greaterThan(DateTime.now().millisecondsSinceEpoch),
      );
      // The stale recurring run count must not leak into the once schedule —
      // against the implicit limit of 1 it would disable it on save forever.
      expect(saved.runCount, 0);
      expect(saved.maxRunCount, 1);
      expect(saved.enabled, isTrue);
    },
  );

  testWidgets('converting once back to recurring clears the one-shot target', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    final seededRunAt = DateTime.now()
        .add(const Duration(hours: 2))
        .millisecondsSinceEpoch;
    await tester.runAsync(() async {
      await setup.cubit.loadForWorkspace('ws1');
      // Seed through the cubit for real app state: a once schedule that
      // already fired and was retired by its implicit limit, still carrying
      // a future target.
      await setup.cubit.save(
        sampleAutomation(
          id: 'once-to-recurring',
          workspaceId: 'ws1',
          sessionId: 'sess-1',
          preset: AutomationSchedulePreset.once,
          runAtMs: seededRunAt,
        ).copyWith(runCount: 1, dtstartMs: seededRunAt),
      );
    });
    addTearDown(setup.cubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          child: AutomationEditorDialog(
            kind: AutomationEditorKind.scheduledMessage,
            workspaceId: 'ws1',
            sessionId: 'sess-1',
            initial: setup.cubit.state.automations
                .where((a) => a.id == 'once-to-recurring')
                .first,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final l10n = l10nOfDialog(tester);

    // Converting to recurring releases the once limit lock (the run-limit
    // field is empty in recurring mode), so the switch is operable again.
    await selectScheduleModeInDialog(
      tester,
      l10n,
      AutomationScheduleMode.recurring,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final enabledSwitch = find.byType(Switch).first;
    expect(tester.widget<Switch>(enabledSwitch).onChanged, isNotNull);
    await tapEnabledSwitch(tester);

    await tester.runAsync(() async {
      await tester.tap(find.text(l10n.save));
      await pumpUntilClosed(tester);
    });

    final saved = setup.cubit.state.automations
        .where((a) => a.id == 'once-to-recurring')
        .single;
    expect(saved.preset, AutomationSchedulePreset.daily);
    // The one-shot target is gone (toJson omits a null runAtMs).
    expect(saved.runAtMs, isNull);
    expect(saved.dtstartMs, seededRunAt);
    // Converting does not reset the run count — only a changed once target
    // does.
    expect(saved.runCount, 1);
    expect(saved.enabled, isTrue);
  });

  testWidgets(
    'fired once automation with unchanged target keeps its limit lock',
    (tester) async {
      final setup = testAutomationSetup();
      final initialRunAt = DateTime.now()
          .subtract(const Duration(hours: 2))
          .millisecondsSinceEpoch;
      await tester.runAsync(() async {
        await setup.cubit.loadForWorkspace('ws1');
        await setup.cubit.save(
          sampleAutomation(
            id: 'fired-stale',
            workspaceId: 'ws1',
            sessionId: 'sess-1',
            preset: AutomationSchedulePreset.once,
            runAtMs: initialRunAt,
          ).copyWith(maxRunCount: 1, runCount: 1, enabled: false),
        );
      });
      addTearDown(setup.cubit.close);

      await tester.pumpWidget(
        RepositoryProvider<HomeStorage>.value(
          value: testHomeStorage,
          child: _host(
            cubit: setup.cubit,
            child: AutomationEditorDialog(
              kind: AutomationEditorKind.scheduledMessage,
              workspaceId: 'ws1',
              sessionId: 'sess-1',
              initial: setup.cubit.state.automations
                  .where((a) => a.id == 'fired-stale')
                  .first,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Unchanged expired target: the limit still applies to the stored
      // runCount, so the switch stays locked off.
      final enabledSwitch = find.byType(Switch).first;
      expect(tester.widget<Switch>(enabledSwitch).onChanged, isNull);
      expect(setup.cubit.state.automations.length, 1);
    },
  );

  testWidgets(
    'past-time error clears when the target is moved into the future',
    (tester) async {
      final setup = testAutomationSetup();
      final clock = _pinnedNoon();
      await tester.runAsync(() async {
        await setup.cubit.loadForWorkspace('ws1');
        await setup.cubit.save(
          sampleAutomation(
            id: 'stale-error',
            workspaceId: 'ws1',
            sessionId: 'sess-1',
            preset: AutomationSchedulePreset.once,
            runAtMs: clock
                .subtract(const Duration(hours: 2))
                .millisecondsSinceEpoch,
          ),
        );
      });
      addTearDown(setup.cubit.close);

      await tester.pumpWidget(
        RepositoryProvider<HomeStorage>.value(
          value: testHomeStorage,
          child: _host(
            cubit: setup.cubit,
            child: AutomationEditorDialog(
              kind: AutomationEditorKind.scheduledMessage,
              workspaceId: 'ws1',
              sessionId: 'sess-1',
              now: () => clock,
              initial: setup.cubit.state.automations
                  .where((a) => a.id == 'stale-error')
                  .first,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final l10n = l10nOfDialog(tester);

      // First save with the unchanged expired target: rejected with the
      // past-time error on the once time field.
      await tester.runAsync(() async {
        await tester.tap(find.text(l10n.save));
        await drainPendingAsyncWork();
      });
      await tester.pump();
      expect(find.text(l10n.automations.schedulePastTime), findsOneWidget);

      // Moving the target into the future must clear that stale error so the
      // next save validates and succeeds instead of being bricked. The
      // automation was disabled by the earlier expiry, so flip the (now
      // unlocked) switch back on too.
      await tester.enterText(
        find.byKey(const Key('tp-time-picker-hour')),
        '23',
      );
      await tester.enterText(
        find.byKey(const Key('tp-time-picker-minute')),
        '59',
      );
      await tester.pump();
      await tapEnabledSwitch(tester);
      await tester.runAsync(() async {
        await tester.tap(find.text(l10n.save));
        await pumpUntilClosed(tester);
      });

      expect(find.byType(AutomationEditorDialog), findsNothing);
      expect(
        setup.cubit.state.automations
            .where((a) => a.id == 'stale-error')
            .single,
        isA<Automation>()
            .having(
              (a) => a.runAtMs,
              'runAtMs',
              greaterThan(clock.millisecondsSinceEpoch),
            )
            .having((a) => a.enabled, 'enabled', isTrue),
      );
    },
  );

  testWidgets('runCommand editor saves a command automation', (tester) async {
    final setup = testAutomationSetup();
    addTearDown(setup.cubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          child: const AutomationEditorDialog(
            kind: AutomationEditorKind.runCommand,
            workspaceId: 'ws1',
            defaultName: 'Nightly',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final l10n = tester.element(find.byType(AutomationEditorDialog)).l10n;

    await tester.enterText(
      find.byKey(const Key('automationCommandField')),
      'echo hi',
    );
    await tester.runAsync(() async {
      await tester.tap(find.text(l10n.save));
      await pumpUntilClosed(tester);
    });

    final saved = (await tester.runAsync(
      () => setup.repo.listForWorkspace('ws1'),
    ))!.single;
    expect(saved.action, AutomationAction.runCommand);
    expect(saved.command, 'echo hi');
    expect(saved.timeoutSeconds, 300);
    expect(saved.catchUpPolicy, AutomationCatchUpPolicy.none);
    expect(saved.message, isEmpty);
    // No explicit folder chosen: the runner resolves the workspace main
    // folder, so nothing is persisted.
    expect(saved.workingDirectoryPath, isNull);
  });

  testWidgets('runCommand editor renders a working-directory picker', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    addTearDown(setup.cubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          child: const AutomationEditorDialog(
            kind: AutomationEditorKind.runCommand,
            workspaceId: 'ws1',
            defaultName: 'Nightly',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final l10n = tester.element(find.byType(AutomationEditorDialog)).l10n;

    expect(find.text(l10n.automations.commandWorkingDirectory), findsOneWidget);
    expect(
      find.text(l10n.automations.commandWorkingDirectoryMain),
      findsOneWidget,
    );
  });

  testWidgets('runCommand fields use the shared inline form chrome', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    addTearDown(setup.cubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          child: const AutomationEditorDialog(
            kind: AutomationEditorKind.runCommand,
            workspaceId: 'ws1',
            defaultName: 'Nightly',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // The command is multiline: TpTextarea clears the global single-line
    // InputDecorationTheme constraints instead of being squashed to 32px.
    expect(
      find.descendant(
        of: find.byKey(const Key('automationCommandField')),
        matching: find.byType(TpTextarea),
      ),
      findsOneWidget,
    );

    final timeout = tester.widget<TpInputFormField>(
      find.byKey(const Key('automationTimeoutField')),
    );
    expect(timeout.layoutStyle, TpFormFieldLayoutStyle.inline);
    expect(timeout.labelWidth, kAutomationEditorFormLabelWidth);

    // Labels belong to the inline form layout, never to InputDecoration:
    // a floating labelText would sit on the outline border.
    for (final key in const [
      Key('automationCommandField'),
      Key('automationTimeoutField'),
    ]) {
      final field = tester.widget<TextField>(
        find
            .descendant(of: find.byKey(key), matching: find.byType(TextField))
            .first,
      );
      expect(field.decoration?.labelText, isNull);
    }

    // The command field clears the global single-line track height; a
    // BoxConstraints.tightFor(height: 32) here is what crushed it to one line.
    final commandField = tester.widget<TextField>(
      find
          .descendant(
            of: find.byKey(const Key('automationCommandField')),
            matching: find.byType(TextField),
          )
          .first,
    );
    expect(commandField.decoration?.constraints?.maxHeight, double.infinity);
  });

  testWidgets('runCommand timeout errors surface on the command field', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    addTearDown(setup.cubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          child: const AutomationEditorDialog(
            kind: AutomationEditorKind.runCommand,
            workspaceId: 'ws1',
            defaultName: 'Nightly',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final l10n = tester.element(find.byType(AutomationEditorDialog)).l10n;

    await tester.enterText(
      find.byKey(const Key('automationCommandField')),
      'echo hi',
    );
    await tester.enterText(
      find.byKey(const Key('automationTimeoutField')),
      '10',
    );
    await tester.tap(find.text(l10n.save));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text(l10n.automations.commandTimeoutRange), findsOneWidget);
    expect(find.byType(AutomationEditorDialog), findsOneWidget);
    expect(
      await tester.runAsync(() => setup.repo.listForWorkspace('ws1')),
      isEmpty,
    );
  });

  testWidgets('runCommand editor blocks an empty command', (tester) async {
    final setup = testAutomationSetup();
    addTearDown(setup.cubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          child: const AutomationEditorDialog(
            kind: AutomationEditorKind.runCommand,
            workspaceId: 'ws1',
            defaultName: 'Nightly',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final l10n = tester.element(find.byType(AutomationEditorDialog)).l10n;

    await tester.tap(find.text(l10n.save));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text(l10n.automations.commandRequired), findsOneWidget);
    expect(find.byType(AutomationEditorDialog), findsOneWidget);
    expect(
      await tester.runAsync(() => setup.repo.listForWorkspace('ws1')),
      isEmpty,
    );
  });

  test('kindForAutomation maps every action', () {
    expect(
      kindForAutomation(sampleAutomation(id: 'a', workspaceId: 'ws1')),
      AutomationEditorKind.launchPrompt,
    );
    expect(
      kindForAutomation(
        sampleAutomation(id: 'b', workspaceId: 'ws1', sessionId: 'sess-1'),
      ),
      AutomationEditorKind.scheduledMessage,
    );
    expect(
      kindForAutomation(
        Automation(
          id: 'c',
          name: 'Nightly',
          action: AutomationAction.runCommand,
          workspaceId: 'ws1',
          command: 'make',
          message: '',
          preset: AutomationSchedulePreset.daily,
          hourMinute: '02:00',
          timezone: 'UTC',
          dtstartMs: 1,
          createdAtMs: 1,
          updatedAtMs: 1,
        ),
      ),
      AutomationEditorKind.runCommand,
    );
  });

  testWidgets('bound session scopes preset dropdown to its CLI', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    final chatCubit = _chatCubitWithSessions([
      _simpleSession(
        'sess-codex',
        cli: const AgentId('codex'),
        display: 'Codex session',
      ),
    ]);
    final cliPresetsCubit = _cliPresetsCubitWithTwoClis();
    addTearDown(setup.cubit.close);
    addTearDown(chatCubit.close);
    addTearDown(cliPresetsCubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          chatCubit: chatCubit,
          cliPresetsCubit: cliPresetsCubit,
          child: AutomationEditorDialog(
            workspaceId: 'ws1',
            initial: _boundAutomation(
              presetId: 'p-codex',
              sessionId: 'sess-codex',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final l10n = tester.element(find.byType(AutomationEditorDialog)).l10n;
    final presetSelect = find.descendant(
      of: find.byType(CliPresetDropdownField),
      matching: find.byType(TpSelect<String>),
    );
    expect(tester.widget<TpSelect<String>>(presetSelect).items, ['p-codex']);
    expect(find.text(l10n.automations.presetScopeHint), findsOneWidget);
    expect(find.text(l10n.automations.boundSession), findsOneWidget);
    expect(find.text('Codex session'), findsOneWidget);
  });

  testWidgets('unbind keeps reuseSession and clears sessionId on save', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    final chatCubit = _chatCubitWithSessions([
      _simpleSession(
        'sess-codex',
        cli: const AgentId('codex'),
        display: 'Codex session',
      ),
    ]);
    final cliPresetsCubit = _cliPresetsCubitWithTwoClis();
    addTearDown(setup.cubit.close);
    addTearDown(chatCubit.close);
    addTearDown(cliPresetsCubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          chatCubit: chatCubit,
          cliPresetsCubit: cliPresetsCubit,
          child: AutomationEditorDialog(
            workspaceId: 'ws1',
            initial: _boundAutomation(
              presetId: 'p-codex',
              sessionId: 'sess-codex',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final l10n = tester.element(find.byType(AutomationEditorDialog)).l10n;

    await tester.ensureVisible(
      find.byKey(const Key('automationUnbindSession')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('automationUnbindSession')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text(l10n.save));
      await pumpUntilClosed(tester);
    });

    expect(setup.cubit.state.automations, hasLength(1));
    final saved = setup.cubit.state.automations.single;
    expect(saved.sessionId, isNull);
    expect(saved.reuseSession, isTrue);
  });

  testWidgets('switching session re-aligns presetId to the new CLI', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    final chatCubit = _chatCubitWithSessions([
      _simpleSession(
        'sess-codex',
        cli: const AgentId('codex'),
        display: 'Codex session',
      ),
      _simpleSession(
        'sess-claude',
        cli: const AgentId('claude'),
        display: 'Claude session',
      ),
    ]);
    final cliPresetsCubit = _cliPresetsCubitWithTwoClis();
    addTearDown(setup.cubit.close);
    addTearDown(chatCubit.close);
    addTearDown(cliPresetsCubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          chatCubit: chatCubit,
          cliPresetsCubit: cliPresetsCubit,
          child: AutomationEditorDialog(
            workspaceId: 'ws1',
            initial: _boundAutomation(
              presetId: 'p-codex',
              sessionId: 'sess-codex',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final l10n = tester.element(find.byType(AutomationEditorDialog)).l10n;

    await tester.ensureVisible(
      find.byKey(const Key('automationSwitchSession')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('automationSwitchSession')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Claude session').last);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text(l10n.save));
      await pumpUntilClosed(tester);
    });

    expect(setup.cubit.state.automations, hasLength(1));
    final saved = setup.cubit.state.automations.single;
    expect(saved.sessionId, 'sess-claude');
    expect(saved.presetId, 'p-claude');
    expect(saved.reuseSession, isTrue);
  });

  testWidgets('preset CLI mismatch blocks save', (tester) async {
    final setup = testAutomationSetup();
    final chatCubit = _chatCubitWithSessions([
      _simpleSession(
        'sess-codex',
        cli: const AgentId('codex'),
        display: 'Codex session',
      ),
    ]);
    final cliPresetsCubit = _cliPresetsCubitWithTwoClis();
    addTearDown(setup.cubit.close);
    addTearDown(chatCubit.close);
    addTearDown(cliPresetsCubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          chatCubit: chatCubit,
          cliPresetsCubit: cliPresetsCubit,
          child: AutomationEditorDialog(
            workspaceId: 'ws1',
            initial: _boundAutomation(
              presetId: 'p-claude',
              sessionId: 'sess-codex',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final l10n = tester.element(find.byType(AutomationEditorDialog)).l10n;

    await tester.tap(find.text(l10n.save));
    await tester.pumpAndSettle();
    expect(find.text(l10n.automations.presetCliMismatch), findsOneWidget);
    expect(setup.cubit.state.automations, isEmpty);
  });

  testWidgets('rejected mismatch save recovers after unbind and re-save', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    final chatCubit = _chatCubitWithSessions([
      _simpleSession(
        'sess-codex',
        cli: const AgentId('codex'),
        display: 'Codex session',
      ),
    ]);
    final cliPresetsCubit = _cliPresetsCubitWithTwoClis();
    addTearDown(setup.cubit.close);
    addTearDown(chatCubit.close);
    addTearDown(cliPresetsCubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          chatCubit: chatCubit,
          cliPresetsCubit: cliPresetsCubit,
          child: AutomationEditorDialog(
            workspaceId: 'ws1',
            initial: _boundAutomation(
              presetId: 'p-claude',
              sessionId: 'sess-codex',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final l10n = tester.element(find.byType(AutomationEditorDialog)).l10n;

    // First save is rejected: the preset CLI does not match the bound
    // session's CLI, leaving a forced error on the preset field.
    await tester.tap(find.text(l10n.save));
    await tester.pumpAndSettle();
    expect(find.text(l10n.automations.presetCliMismatch), findsOneWidget);
    expect(setup.cubit.state.automations, isEmpty);

    // Unbinding drops the CLI constraint. The preset field keeps its
    // ValueKey (presetId is unchanged), so the forced error is not cleared by
    // a remount and must be reset on the next save or form.validate() stays
    // false forever.
    await tester.ensureVisible(
      find.byKey(const Key('automationUnbindSession')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('automationUnbindSession')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text(l10n.save));
      await pumpUntilClosed(tester);
    });

    expect(setup.cubit.state.automations, hasLength(1));
    final saved = setup.cubit.state.automations.single;
    expect(saved.sessionId, isNull);
    expect(saved.reuseSession, isTrue);
  });

  testWidgets('team mode offers switch/unbind without a preset field', (
    tester,
  ) async {
    final setup = testAutomationSetup();
    final chatCubit = _chatCubitWithSessions([
      AppSession(
        sessionId: 'sess-team',
        workspaceId: 'ws1',
        display: 'Team session',
        sessionTeam: 'team-1',
        createdAt: 1,
      ),
    ]);
    final launchProfileCubit = _teamLaunchProfileCubit();
    addTearDown(setup.cubit.close);
    addTearDown(chatCubit.close);
    addTearDown(launchProfileCubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          chatCubit: chatCubit,
          launchProfileCubit: launchProfileCubit,
          child: AutomationEditorDialog(
            workspaceId: 'ws1',
            initial: _boundAutomation(
              presetId: '',
              sessionId: 'sess-team',
              isPersonal: false,
              teamId: 'team-1',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final l10n = tester.element(find.byType(AutomationEditorDialog)).l10n;

    expect(find.byKey(const Key('automationUnbindSession')), findsOneWidget);
    expect(find.text(l10n.presetPickerTitle), findsNothing);
    await tester.ensureVisible(
      find.byKey(const Key('automationUnbindSession')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('automationUnbindSession')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text(l10n.save));
      await pumpUntilClosed(tester);
    });

    expect(setup.cubit.state.automations, hasLength(1));
    expect(setup.cubit.state.automations.single.sessionId, isNull);
  });

  testWidgets('launch prompt saves the custom session title', (tester) async {
    final setup = testAutomationSetup();
    final chatCubit = _chatCubitWithWorkspace();
    final cliPresetsCubit = _cliPresetsCubitWithPreset();
    addTearDown(setup.cubit.close);
    addTearDown(chatCubit.close);
    addTearDown(cliPresetsCubit.close);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: _host(
          cubit: setup.cubit,
          chatCubit: chatCubit,
          cliPresetsCubit: cliPresetsCubit,
          child: AutomationEditorDialog(
            initial: sampleAutomation(id: 'edit-title', workspaceId: 'ws1'),
            workspaceId: 'ws1',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final l10n = tester.element(find.byType(AutomationEditorDialog)).l10n;

    await tester.enterText(
      find.byKey(const Key('automationSessionTitleField')),
      '  Inbox digest  ',
    );
    await tester.runAsync(() async {
      await tester.tap(find.text(l10n.save));
      await pumpUntilClosed(tester);
    });

    final persisted = await tester.runAsync(
      () => setup.repo.listForWorkspace('ws1'),
    );
    expect(persisted!.single.sessionTitle, 'Inbox digest');
  });
}

AppLocalizations l10nOfDialog(WidgetTester tester) =>
    tester.element(find.byType(AutomationEditorDialog)).l10n;

Future<void> selectScheduleModeInDialog(
  WidgetTester tester,
  AppLocalizations l10n,
  AutomationScheduleMode mode,
) async {
  await tester.tap(find.byType(TpSelect<AutomationScheduleMode>));
  await tester.pumpAndSettle();
  await tester.tap(find.text(scheduleModeLabel(l10n, mode)).last);
  await tester.pumpAndSettle();
}

/// Turns the enabled switch on, leaving an already-enabled schedule untouched.
///
/// Whether the switch starts on or off depends on the *wall clock* (an expired
/// automation is loaded disabled), which the pinned test clock does not
/// control. An unconditional tap would therefore turn an enabled schedule off
/// when the suite runs before the pinned target time.
Future<void> tapEnabledSwitch(WidgetTester tester) async {
  final switchFinder = find.byType(Switch).first;
  await tester.ensureVisible(switchFinder);
  await tester.pumpAndSettle();
  if (tester.widget<Switch>(switchFinder).value) return;
  await tester.tap(switchFinder);
  await tester.pump();
}

/// Drains until the editor dialog pops after a successful save (the dialog
/// closes itself once [AutomationCubit.save] resolves; repository IO runs
/// outside the fake clock). A rejected save keeps the dialog open and the
/// deadline exhausts harmlessly.
Future<void> pumpUntilClosed(
  WidgetTester tester, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (find.byType(AutomationEditorDialog).evaluate().isNotEmpty &&
      DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 10));
    await drainPendingAsyncWork();
  }
}
