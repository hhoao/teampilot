import 'dart:io';
import 'package:teampilot_common/agent_id.dart';
import 'package:shared_ui/shared_ui.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/cubits/cli_presets_cubit.dart';
import 'package:teampilot/cubits/launch_profile_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/pages/onboarding/steps/default_preset_step.dart';
import 'package:teampilot/repositories/cli_presets_repository.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/widgets/app_provider/cli_effort_picker_field.dart';
import 'package:teampilot/widgets/app_provider/provider_model_picker_field.dart';

import '../../support/in_memory_filesystem.dart';
import '../../support/post_frame_test_harness.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

/// Test-only cubit that seeds provider state without disk I/O.
class _SeededAppProviderCubit extends AppProviderCubit {
  _SeededAppProviderCubit(AppProviderState initial)
    : super(
        cliToolRegistry: AgentCatalog.instance,
        storage: buildTestHomeStorage(),
        repository: testAppProviderRepository(storage: buildTestHomeStorage()),
      ) {
    emit(initial);
  }
}

Future<void> _pumpDefaultPresetStep(
  WidgetTester tester, {
  required AppProviderState providerState,
}) async {
  final providerCubit = _SeededAppProviderCubit(providerState);
  addTearDown(providerCubit.close);

  final launchRoot = Directory.systemTemp.createTempSync('onboarding_preset_');
  addTearDown(() => launchRoot.deleteSync(recursive: true));

  final launchCubit = LaunchProfileCubit(
    cliToolRegistry: AgentCatalog.instance,
    storage: testHomeStorage,
    repository: testLaunchProfileRepository(launchRoot),
    sessionRepository: SessionRepository(
      registry: AgentCatalog.instance,
      storage: testHomeStorage,
    ),
    executableResolver: () => 'claude',
  );
  addTearDown(launchCubit.close);

  final cliPresetsCubit = CliPresetsCubit(
    repository: CliPresetsRepository(
      fs: InMemoryFilesystem(),
      presetsPath: '/cli-presets.json',
    ),
  );
  addTearDown(cliPresetsCubit.close);

  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: appLocalizationsSupportedLocales,
      locale: const Locale('en'),
      home: MultiBlocProvider(
        providers: [
          BlocProvider.value(value: launchCubit),
          BlocProvider.value(value: cliPresetsCubit),
          BlocProvider<AppProviderCubit>.value(value: providerCubit),
        ],
        child: AgentCatalogScope(
          registry: AgentCatalog.instance,
          child: const Scaffold(
            body: SingleChildScrollView(child: OnboardingDefaultPresetStep()),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  testWidgets(
    'shows CLI picker when default CLI has no providers so user can switch',
    (tester) async {
      await _pumpDefaultPresetStep(
        tester,
        providerState: AppProviderState(
          providersByCli: {
            AgentId('claude'): [],
            AgentId('codex'): [
              AppProviderConfig(
                id: 'codex-openai',
                cli: AgentId('codex'),
                name: 'OpenAI',
                baseUrl: 'https://api.openai.com',
                defaultModel: 'gpt-5',
              ),
            ],
          },
        ),
      );

      expect(
        find.text(
          'No providers to choose from. Skip this step or add providers in Settings.',
        ),
        findsOneWidget,
      );
      // Regression: empty-provider state used to hide the CLI picker entirely,
      // trapping users who picked a CLI with no providers.
      expect(find.text('CLI backend'), findsOneWidget);
      expect(find.byType(TpCompactSelect<String>), findsOneWidget);
    },
  );

  testWidgets(
    'shows model and effort when providers exist even before explicit pick',
    (tester) async {
      await _pumpDefaultPresetStep(
        tester,
        providerState: AppProviderState(
          providersByCli: {
            AgentId('claude'): [
              AppProviderConfig(
                id: 'packy',
                cli: AgentId('claude'),
                name: 'Packy',
                baseUrl: 'https://api.example.com',
                defaultModel: 'claude-sonnet-4-6',
              ),
            ],
          },
        ),
      );

      expect(find.text('Default model'), findsOneWidget);
      expect(find.byType(ProviderModelPickerField), findsOneWidget);
      expect(find.text('Reasoning effort'), findsOneWidget);
      expect(find.byType(CliEffortPickerField), findsOneWidget);
    },
  );

  testWidgets('shows model and effort after switching CLI that has providers', (
    tester,
  ) async {
    await _pumpDefaultPresetStep(
      tester,
      providerState: AppProviderState(
        providersByCli: {
          AgentId('claude'): [
            AppProviderConfig(
              id: 'packy',
              cli: AgentId('claude'),
              name: 'Packy',
              baseUrl: 'https://api.example.com',
              defaultModel: 'claude-sonnet-4-6',
            ),
          ],
          AgentId('codex'): [
            AppProviderConfig(
              id: 'codex-openai',
              cli: AgentId('codex'),
              name: 'OpenAI',
              baseUrl: 'https://api.openai.com',
              defaultModel: 'gpt-5',
            ),
          ],
        },
      ),
    );

    await tester.tap(find.byType(TpCompactSelect<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Codex').last);
    await tester.pumpAndSettle();

    expect(find.text('Default model'), findsOneWidget);
    expect(find.byType(ProviderModelPickerField), findsOneWidget);
    expect(find.text('Reasoning effort'), findsOneWidget);
    expect(find.byType(CliEffortPickerField), findsOneWidget);
  });

  testWidgets(
    'shows model and effort when preset provider id is empty but providers exist',
    (tester) async {
      final providerCubit = _SeededAppProviderCubit(
        AppProviderState(
          providersByCli: {
            AgentId('claude'): [
              AppProviderConfig(
                id: 'packy',
                cli: AgentId('claude'),
                name: 'Packy',
                baseUrl: 'https://api.example.com',
                defaultModel: 'claude-sonnet-4-6',
              ),
            ],
          },
        ),
      );
      addTearDown(providerCubit.close);

      final launchRoot = Directory.systemTemp.createTempSync(
        'onboarding_preset_',
      );
      addTearDown(() => launchRoot.deleteSync(recursive: true));

      final launchCubit = LaunchProfileCubit(
        cliToolRegistry: AgentCatalog.instance,
        storage: testHomeStorage,
        repository: testLaunchProfileRepository(launchRoot),
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        executableResolver: () => 'claude',
      );
      addTearDown(launchCubit.close);

      final fs = InMemoryFilesystem();
      await fs.writeString(
        '/cli-presets.json',
        '[{"id":"p1","name":"Default","cli":"claude","provider":"","model":"","effort":""}]',
      );
      final cliPresetsCubit = CliPresetsCubit(
        repository: CliPresetsRepository(
          fs: fs,
          presetsPath: '/cli-presets.json',
        ),
      );
      await cliPresetsCubit.load();
      addTearDown(cliPresetsCubit.close);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          locale: const Locale('en'),
          home: MultiBlocProvider(
            providers: [
              BlocProvider.value(value: launchCubit),
              BlocProvider.value(value: cliPresetsCubit),
              BlocProvider<AppProviderCubit>.value(value: providerCubit),
            ],
            child: AgentCatalogScope(
              registry: AgentCatalog.instance,
              child: const Scaffold(
                body: SingleChildScrollView(
                  child: OnboardingDefaultPresetStep(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.text('Default model'), findsOneWidget);
      expect(find.byType(ProviderModelPickerField), findsOneWidget);
      expect(find.text('Reasoning effort'), findsOneWidget);
    },
  );
}
