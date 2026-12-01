import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teampilot/cubits/ai_feature_settings_cubit.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/cubits/cli_presets_cubit.dart';
import 'package:teampilot/cubits/session_preferences_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/pages/config/ai_features_config_section.dart';
import 'package:teampilot/repositories/app_settings_repository.dart';
import 'package:teampilot/repositories/cli_presets_repository.dart';
import 'package:teampilot/repositories/session_preferences_repository.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';

import '../../support/in_memory_filesystem.dart';
import '../../support/post_frame_test_harness.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

void main() {
  setUp(() {
    setUpTestAppStorage();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(tearDownTestAppStorage);

  testWidgets('renders a card per AI feature', (tester) async {
    late Directory temp;
    late AiFeatureSettingsCubit cubit;
    late AppProviderCubit appProviderCubit;
    late CliPresetsCubit cliPresetsCubit;
    late SessionPreferencesCubit sessionPreferencesCubit;

    await tester.runAsync(() async {
      temp = await Directory.systemTemp.createTemp('ai_features_cfg_');
      final prefs = await SharedPreferences.getInstance();
      cubit = AiFeatureSettingsCubit(
        repository: InMemoryAppSettingsRepository(),
      );
      appProviderCubit = AppProviderCubit(
        cliToolRegistry: AgentCatalog.instance,
        storage: testHomeStorage,
        repository: testAppProviderRepository(
          storage: testHomeStorage,
          basePath: temp.path,
        ),
      );
      cliPresetsCubit = CliPresetsCubit(
        repository: CliPresetsRepository(
          fs: InMemoryFilesystem(),
          presetsPath: '/cli-presets.json',
        ),
      );
      sessionPreferencesCubit = SessionPreferencesCubit(
        cliToolRegistry: AgentCatalog.instance,
        repository: SessionPreferencesRepository(prefs),
      );
      await sessionPreferencesCubit.load();
      await cliPresetsCubit.load();
    });

    addTearDown(() async {
      await cubit.close();
      await appProviderCubit.close();
      await cliPresetsCubit.close();
      await sessionPreferencesCubit.close();
      if (await temp.exists()) await temp.delete(recursive: true);
    });

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: AgentCatalogScope(
          registry: AgentCatalog.instance,
          child: MultiBlocProvider(
            providers: [
              BlocProvider.value(value: cubit),
              BlocProvider.value(value: appProviderCubit),
              BlocProvider.value(value: cliPresetsCubit),
              BlocProvider.value(value: sessionPreferencesCubit),
            ],
            child: const Scaffold(
              body: AiFeaturesConfigWorkspace(showHeading: true),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Commit message generation'), findsOneWidget);
    expect(find.text('Team configuration generation'), findsOneWidget);
    expect(find.text('Configure'), findsNWidgets(2));
    expect(find.text('Not configured'), findsNWidgets(2));
  });
}
