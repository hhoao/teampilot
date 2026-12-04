import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/cubits/cli_presets_cubit.dart';
import 'package:teampilot/cubits/expert_hub_cubit.dart';
import 'package:teampilot/cubits/launch_profile_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/pages/expert_hub/expert_landing_picker_sheet.dart';
import 'package:teampilot/pages/home_workspace/home_workspace_team_tab.dart';
import 'package:teampilot/pages/team_config/team_config_section.dart';
import 'package:teampilot/repositories/cli_presets_repository.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/services/expert_hub/builtin_member_templates.dart';
import 'package:teampilot/services/expert_hub/composite_expert_hub_source.dart';
import 'package:teampilot/services/expert_hub/expert_hub_catalog.dart';
import 'package:teampilot/services/expert_hub/expert_hub_source.dart';
import 'package:teampilot/services/expert_hub/local_expert_store.dart';
import '../../support/stub_member_roster_service.dart';

import '../../support/in_memory_filesystem.dart';
import '../../support/post_frame_test_harness.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

class _FakeSource extends CompositeExpertHubSource {
  _FakeSource(this.members)
    : super(
        builtIns: members,
        registry: _EmptyRegistry(),
        localStore: LocalExpertStore(
          fs: InMemoryFilesystem(),
          dirOverride: '/local-templates',
        ),
      );

  final List<DiscoverableMember> members;

  @override
  Future<List<DiscoverableMember>> fetchMembers({
    bool forceRefresh = false,
  }) async => members;
}

class _EmptyRegistry implements ExpertHubSource {
  @override
  Future<List<DiscoverableMember>> fetchMembers({bool forceRefresh = false}) =>
      Future.value(const []);

  @override
  Future<List<String>> categories({bool forceRefresh = false}) =>
      Future.value(const []);
}

/// Offline source returning only the built-in experts so roster slots
/// (`teampilot/builtin/*`) materialize without touching the network —
/// mirrors production wiring (app_shell.attachCatalog); without a catalog
/// materialization is skipped and add-member never lands in `members`.
class _BuiltinExpertSource implements ExpertHubSource {
  @override
  Future<List<DiscoverableMember>> fetchMembers({
    bool forceRefresh = false,
  }) async => builtinExpertMembers();

  @override
  Future<List<String>> categories({bool forceRefresh = false}) async =>
      const [];
}

void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  testWidgets(
    'HomeTeamTab add-member opens expert picker instead of adding immediately',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final leadKey = 'teampilot/builtin/team-lead';
      final expert = builtinExpertMembers().firstWhere(
        (m) => m.key == 'teampilot/builtin/reviewer',
      );

      final team = TeamProfile(
        id: 'team-1',
        name: 'Team',
        cli: AgentId('claude'),
        roster: [
          TeamRosterSlot(id: TeamMemberNaming.teamLeadName, expertKey: leadKey),
        ],
        members: [
          TeamMemberConfig(id: TeamMemberNaming.teamLeadName, name: 'Lead'),
        ],
      );

      final launchCubit = LaunchProfileCubit(
        cliToolRegistry: AgentCatalog.instance,
        storage: testHomeStorage,
        repository: testLaunchProfileRepository(
          Directory.systemTemp.createTempSync('home_team_add_member_'),
        ),
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        executableResolver: () => 'claude',
      )..attachCatalog(ExpertHubCatalog(source: _BuiltinExpertSource()));
      addTearDown(launchCubit.close);
      launchCubit.applyState(
        LaunchProfileState(
          isLoading: false,
          identities: [team],
          selectedTeamId: team.id,
        ),
      );

      final expertHubCubit = ExpertHubCubit(
        source: _FakeSource([expert]),
        loadFavorites: () async => const {},
        saveFavoriteToggle: (_) async => true,
        memberRosterService: stubMemberRosterService(),
        launchProfiles: () => launchCubit,
      );
      addTearDown(expertHubCubit.close);
      await expertHubCubit.load();

      final cliPresetsCubit = CliPresetsCubit(
        repository: CliPresetsRepository(
          fs: InMemoryFilesystem(),
          presetsPath: '/cli-presets.json',
        ),
      );
      addTearDown(cliPresetsCubit.close);

      final providerCubit = AppProviderCubit(
        cliToolRegistry: AgentCatalog.instance,
        storage: testHomeStorage,
        repository: testAppProviderRepository(storage: testHomeStorage),
      );
      addTearDown(providerCubit.close);

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            RepositoryProvider<HomeStorage>.value(value: testHomeStorage),
            BlocProvider.value(value: launchCubit),
            BlocProvider.value(value: expertHubCubit),
            BlocProvider.value(value: cliPresetsCubit),
            BlocProvider.value(value: providerCubit),
          ],
          child: AgentCatalogScope(
            registry: AgentCatalog.instance,
            child: MaterialApp(
              localizationsDelegates: appLocalizationsDelegates,
              supportedLocales: appLocalizationsSupportedLocales,
              home: Scaffold(
                body: HomeTeamTab(
                  team: team,
                  section: TeamConfigSection.members,
                  cubit: launchCubit,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.byIcon(Icons.person_add_alt_1_outlined), findsOneWidget);
      expect(launchCubit.state.selectedTeam!.members, hasLength(1));

      await tester.tap(find.byIcon(Icons.person_add_alt_1_outlined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(ExpertLandingPickerDialog), findsOneWidget);
      expect(launchCubit.state.selectedTeam!.members, hasLength(1));

      await tester.tap(find.text(expert.name));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(ExpertLandingPickerDialog), findsOneWidget);
      expect(find.text('Confirm'), findsOneWidget);
      expect(launchCubit.state.selectedTeam!.members, hasLength(1));

      await tester.tap(find.text('Confirm'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(ExpertLandingPickerDialog), findsNothing);
      expect(launchCubit.state.selectedTeam!.members, hasLength(2));
      expect(launchCubit.state.selectedTeam!.roster.last.expertKey, expert.key);
    },
  );
}
