import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/ai_feature_settings_cubit.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/cubits/cli_presets_cubit.dart';
import 'package:teampilot/cubits/launch_profile_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/pages/home_workspace/home_workspace_new_team_dialog.dart';
import 'package:teampilot/repositories/app_settings_repository.dart';
import 'package:teampilot/repositories/cli_presets_repository.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/workspace/workspace_pane_policy.dart';
import 'package:teampilot/services/expert_hub/local_expert_store.dart';

import '../../support/in_memory_filesystem.dart';
import '../../support/post_frame_test_harness.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

class _SeededAppProviderCubit extends AppProviderCubit {
  _SeededAppProviderCubit()
    : super(
        cliToolRegistry: AgentCatalog.instance,
        storage: buildTestHomeStorage(),
        repository: testAppProviderRepository(storage: buildTestHomeStorage()),
      ) {
    emit(const AppProviderState());
  }
}

LaunchProfileCubit _launchCubit() {
  final cubit = LaunchProfileCubit(
    cliToolRegistry: AgentCatalog.instance,
    storage: testHomeStorage,
    repository: testLaunchProfileRepository(
      Directory.systemTemp.createTempSync('new_team_dialog_'),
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

void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  testWidgets('wide: desktop header and shrink-wrap (no mobile chevron)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final teamCubit = _launchCubit();
    addTearDown(teamCubit.close);
    final presets = CliPresetsCubit(
      repository: CliPresetsRepository(
        fs: testHomeStorage.fs,
        presetsPath: '${testHomeStorage.paths.basePath}/cli-presets.json',
      ),
    );
    addTearDown(presets.close);
    final ai = AiFeatureSettingsCubit(
      repository: InMemoryAppSettingsRepository(),
    );
    addTearDown(ai.close);
    final providers = _SeededAppProviderCubit();
    addTearDown(providers.close);

    final scheme = ColorScheme.fromSeed(seedColor: Colors.indigo);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<LaunchProfileCubit>.value(value: teamCubit),
          BlocProvider<AiFeatureSettingsCubit>.value(value: ai),
          BlocProvider<AppProviderCubit>.value(value: providers),
          BlocProvider<CliPresetsCubit>.value(value: presets),
        ],
        child: MaterialApp(
          builder: (context, child) =>
              AgentCatalogScope(registry: AgentCatalog.instance, child: child!),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          theme: ThemeData(
            colorScheme: scheme,
            useMaterial3: true,
            dialogTheme: buildTpDialogTheme(
              colorScheme: scheme,
              textTheme: ThemeData.light().textTheme,
            ),
          ),
          home: TpTheme(
            data: TpThemeData.fromColorScheme(scheme, scale: 1.0),
            child: AgentCatalogScope(
              registry: AgentCatalog.instance,
              child: Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () {
                      showHomeNewTeamDialog(
                        context,
                        teamCubit,
                        expertStore: LocalExpertStore(
                          fs: InMemoryFilesystem(),
                          dirOverride: AppPaths(
                            '/tp',
                          ).memberHubLocalTemplatesDir,
                        ),
                      );
                    },
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.byType(TpDialogPageShell), findsOneWidget);
    expect(find.byType(TpDialogHeader), findsOneWidget);
    expect(find.byType(TpDialogMobileNavBar), findsNothing);
    expect(find.byIcon(Icons.chevron_left_rounded), findsNothing);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);

    final shellRect = tester.getRect(find.byType(TpDialogPageShell));
    expect(shellRect.height, lessThan(700));
    expect(
      MediaQuery.sizeOf(tester.element(find.byType(TpDialogPageShell))).width,
      greaterThanOrEqualTo(WorkspacePanePolicy.narrowBreakpointWidth),
    );
  });
}
