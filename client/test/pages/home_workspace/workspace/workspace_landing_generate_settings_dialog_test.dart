import 'package:teampilot_common/agent_id.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/ai_feature_settings_cubit.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/cubits/cli_presets_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/ai_feature_setting.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/team_generation_settings.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_landing_generate_settings_dialog.dart';
import 'package:teampilot/repositories/app_settings_repository.dart';
import 'package:teampilot/repositories/cli_presets_repository.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/chat/team_generation/team_generation_settings_store.dart';

import '../../../support/in_memory_filesystem.dart';
import '../../../support/post_frame_test_harness.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

const _providerId = 'test-provider';
const _modelId = 'test-model';

class _SeededAppProviderCubit extends AppProviderCubit {
  _SeededAppProviderCubit()
    : super(
        cliToolRegistry: AgentCatalog.instance,
        storage: buildTestHomeStorage(),
        repository: testAppProviderRepository(storage: buildTestHomeStorage()),
      ) {
    emit(
      AppProviderState(
        providersByCli: {
          AgentId('claude'): [
            AppProviderConfig(
              id: _providerId,
              cli: AgentId('claude'),
              name: 'Test provider',
            ),
          ],
        },
      ),
    );
  }
}

final _generatorSetting = AiFeatureSetting(
  cli: AgentId('claude'),
  providerId: _providerId,
  model: _modelId,
);

final _modelPool = [
  GenerateModelPoolEntry(
    id: 'pool-entry',
    cli: AgentId('claude'),
    provider: _providerId,
    model: _modelId,
  ),
];

Widget buildGenerateSettingsTestHost() {
  final aiSettingsCubit = AiFeatureSettingsCubit(
    repository: InMemoryAppSettingsRepository(),
  );
  final appProviderCubit = _SeededAppProviderCubit();
  final presetsCubit = CliPresetsCubit(
    repository: CliPresetsRepository(
      fs: InMemoryFilesystem(),
      presetsPath: '/cli-presets.json',
    ),
  );
  final scheme = ColorScheme.fromSeed(seedColor: Colors.indigo);

  return MultiRepositoryProvider(
    providers: [RepositoryProvider<HomeStorage>.value(value: testHomeStorage)],
    child: MultiBlocProvider(
      providers: [
        BlocProvider<AiFeatureSettingsCubit>(create: (_) => aiSettingsCubit),
        BlocProvider<AppProviderCubit>(create: (_) => appProviderCubit),
        BlocProvider<CliPresetsCubit>(create: (_) => presetsCubit),
      ],
      child: AgentCatalogScope(
        registry: AgentCatalog.instance,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          theme: ThemeData(colorScheme: scheme, useMaterial3: true),
          home: TpTheme(
            data: TpThemeData.fromColorScheme(scheme, scale: 1),
            child: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () {
                    showWorkspaceLandingGenerateSettingsDialog(
                      context,
                      presets: const <CliPreset>[],
                      generatorSetting: _generatorSetting,
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _waitForGenerateSettingsLoad(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late TeamGenerationSettingsStore testSettingsStore;

  setUp(() async {
    setUpTestAppStorage();
    installTestHomeStorage(
      filesystem: InMemoryFilesystem(),
      paths: AppPaths('/test-home'),
    );
    testSettingsStore = TeamGenerationSettingsStore(storage: testHomeStorage);
    await testSettingsStore.save(TeamGenerationSettings(modelPool: _modelPool));
  });
  tearDown(tearDownTestAppStorage);

  test('native team launchable excludes non-native clis like codex', () {
    final registry = AgentCatalog.instance;
    final nativeIds = {
      for (final definition in registry.nativeTeamLaunchable) definition.id,
    };

    expect(nativeIds, contains(const AgentId('claude')));
    expect(nativeIds, isNot(contains(const AgentId('codex'))));
    expect(nativeIds, isNot(contains(const AgentId('cursor'))));
  });

  test(
    'generator may use any launchable cli even when native team is locked',
    () {
      final registry = AgentCatalog.instance;
      final launchable = {
        for (final definition in registry.launchable) definition.id,
      };
      final native = {
        for (final definition in registry.nativeTeamLaunchable) definition.id,
      };

      // Product rule: pool is native-filtered; generator is not.
      expect(launchable.difference(native), isNotEmpty);
      expect(launchable, contains(const AgentId('codex')));
    },
  );

  testWidgets('loads three and saves a larger minimum', (tester) async {
    await tester.pumpWidget(buildGenerateSettingsTestHost());
    await tester.tap(find.text('Open'));
    await _waitForGenerateSettingsLoad(tester);

    final minimumField = find.byKey(
      const ValueKey('team-generate-minimum-members'),
    );
    expect(minimumField, findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('Minimum team members'), findsOneWidget);
    expect(
      find.text(
        'The generated team will include at least this many distinct roles.',
      ),
      findsOneWidget,
    );

    await tester.enterText(minimumField, '8');
    await tester.tap(find.text('Save'));
    await _waitForGenerateSettingsLoad(tester);

    expect((await testSettingsStore.load()).minimumMemberCount, 8);
  });

  testWidgets('blocks values below three', (tester) async {
    await tester.pumpWidget(buildGenerateSettingsTestHost());
    await tester.tap(find.text('Open'));
    await _waitForGenerateSettingsLoad(tester);

    await tester.enterText(
      find.byKey(const ValueKey('team-generate-minimum-members')),
      '2',
    );
    await tester.pump();

    expect(find.text('Minimum must be at least 3.'), findsOneWidget);
  });

  testWidgets('blocks empty and non-integer values', (tester) async {
    await tester.pumpWidget(buildGenerateSettingsTestHost());
    await tester.tap(find.text('Open'));
    await _waitForGenerateSettingsLoad(tester);

    final minimumField = find.byKey(
      const ValueKey('team-generate-minimum-members'),
    );
    await tester.enterText(minimumField, 'not-a-number');
    await tester.pump();

    expect(find.text('Minimum must be at least 3.'), findsOneWidget);
    final saveButton = find.ancestor(
      of: find.text('Save'),
      matching: find.byType(TextButton),
    );
    expect(tester.widget<TextButton>(saveButton).onPressed, isNull);

    await tester.enterText(minimumField, '');
    await tester.pump();

    expect(find.text('Minimum must be at least 3.'), findsOneWidget);
  });
}
