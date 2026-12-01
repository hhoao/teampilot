import 'package:teampilot_common/agent_id.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/widgets/compose/simple_custom_launch_dialog.dart';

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

final _claudeProviders = AppProviderState(
  providersByCli: {
    AgentId('claude'): [
      AppProviderConfig(
        id: 'claude-official',
        cli: AgentId('claude'),
        name: 'Official',
        defaultModel: 'sonnet',
      ),
    ],
  },
);

Widget _host({required AppProviderCubit providers, required Widget home}) {
  // Scope + cubit must wrap MaterialApp so showDialog overlays inherit them.
  return AgentCatalogScope(
    registry: AgentCatalog.instance,
    child: BlocProvider<AppProviderCubit>.value(
      value: providers,
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: home,
      ),
    ),
  );
}

void main() {
  setUpAll(setUpTestAppStorage);
  tearDownAll(tearDownTestAppStorage);

  test('SimpleCustomLaunchResult holds four-tuple', () {
    const result = SimpleCustomLaunchResult(
      cli: AgentId('cursor'),
      provider: 'cursor-account',
      model: 'gpt',
      effort: 'high',
    );
    expect(result.cli, const AgentId('cursor'));
    expect(result.provider, 'cursor-account');
    expect(result.model, 'gpt');
    expect(result.effort, 'high');
  });

  testWidgets('locked-cli dialog shows title and confirm returns seed', (
    tester,
  ) async {
    final providers = _SeededAppProviderCubit(_claudeProviders);
    addTearDown(providers.close);

    SimpleCustomLaunchResult? result;
    await tester.pumpWidget(
      _host(
        providers: providers,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showSimpleCustomLaunchDialog(
                  context,
                  initialCli: const AgentId('claude'),
                  initialProvider: 'claude-official',
                  initialModel: 'sonnet',
                  initialEffort: '',
                  lockCli: true,
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Custom launch'), findsOneWidget);
    expect(find.text('Confirm'), findsOneWidget);

    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.cli, const AgentId('claude'));
    expect(result!.provider, 'claude-official');
    expect(result!.model, 'sonnet');
    expect(result!.effort, '');
  });

  testWidgets(
    'landing dialog with null initialCli allows confirm returning Claude',
    (tester) async {
      final providers = _SeededAppProviderCubit(_claudeProviders);
      addTearDown(providers.close);

      SimpleCustomLaunchResult? result;
      await tester.pumpWidget(
        _host(
          providers: providers,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showSimpleCustomLaunchDialog(
                    context,
                    initialCli: null,
                    initialProvider: '',
                    initialModel: '',
                    initialEffort: '',
                    lockCli: false,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Custom launch'), findsOneWidget);
      final confirm = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Confirm'),
      );
      expect(confirm.onPressed, isNotNull);

      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.cli, const AgentId('claude'));
      expect(result!.provider, '');
      expect(result!.model, '');
      expect(result!.effort, '');
    },
  );
}
