import 'package:teampilot_common/agent_id.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/widgets/cli_launch_config/launch_four_tuple_picker.dart';
import 'package:teampilot/widgets/compose/compose_model_preset_chip.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

class _MockAppProviderCubit extends Mock implements AppProviderCubit {}

void main() {
  test('preset selection snapshots its launch four-tuple', () {
    final tuple = tupleFromCascadeSelection(
      value: 'preset-1',
      presets: [
        CliPreset(
          id: 'preset-1',
          name: 'Work',
          cli: AgentId('claude'),
          provider: 'anthropic',
          model: 'claude-sonnet',
          effort: 'high',
          createdAt: 1,
          updatedAt: 2,
        ),
      ],
    );

    expect(tuple?.cli, const AgentId('claude'));
    expect(tuple?.providerId, 'anthropic');
    expect(tuple?.modelId, 'claude-sonnet');
    expect(tuple?.effort, 'high');
  });

  test('cascade model selection returns a launch four-tuple', () {
    final tuple = tupleFromCascadeSelection(
      value: const CascadeModelPick(
        cli: AgentId('codex'),
        providerId: 'openai',
        modelId: 'gpt-5',
      ),
      presets: const [],
    );

    expect(tuple?.cli, const AgentId('codex'));
    expect(tuple?.providerId, 'openai');
    expect(tuple?.modelId, 'gpt-5');
    expect(tuple?.effort, isEmpty);
  });

  testWidgets('builds with save hidden and manage shown by default', (
    tester,
  ) async {
    final providerCubit = _MockAppProviderCubit();
    when(() => providerCubit.state).thenReturn(const AppProviderState());
    when(
      () => providerCubit.stream,
    ).thenAnswer((_) => const Stream<AppProviderState>.empty());
    final colorScheme = ColorScheme.fromSeed(seedColor: Colors.blue);

    await tester.pumpWidget(
      BlocProvider<AppProviderCubit>.value(
        value: providerCubit,
        child: AgentCatalogScope(
          registry: AgentCatalog.instance,
          child: MaterialApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: appLocalizationsSupportedLocales,
            home: TpTheme(
              data: TpThemeData.fromColorScheme(colorScheme, scale: 1),
              child: Scaffold(
                body: LaunchFourTuplePicker(
                  value: null,
                  cliItems: [const AgentId('claude')],
                  presets: const [],
                  onChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Use preset'), findsOneWidget);
    await tester.tap(find.text('Use preset'));
    await tester.pumpAndSettle();
    expect(find.text('Add Preset'), findsOneWidget);
    expect(find.text('Save current as preset…'), findsNothing);
  });
}
