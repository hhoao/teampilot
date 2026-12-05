import 'dart:async';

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

import '../../support/test_agent_catalog.dart';

class _MockAppProviderCubit extends Mock implements AppProviderCubit {}

class _FakeRefreshableCapability implements RefreshableProviderModelCapability {
  final ChangeNotifier updates = ChangeNotifier();

  var candidates = <String>[];
  AppProviderConfig? lastProvider;
  String? lastProviderId;
  var refreshCalls = 0;
  Completer<void>? refreshGate;
  bool? lastForceRefresh;

  @override
  String? get defaultOfficialProviderId => null;

  @override
  String modelCatalogSourceKey({
    required AppProviderConfig? provider,
    required String providerId,
  }) => providerId.trim();

  @override
  ProviderModelPickerMode pickerMode(AppProviderConfig provider) =>
      ProviderModelPickerMode.catalogWithCustomEntry;

  @override
  List<String> modelCandidates({
    required AppProviderConfig? provider,
    required String providerId,
    required String currentModel,
  }) => candidates;

  @override
  Listenable get catalogUpdates => updates;

  @override
  bool isApplicable({required String model}) => true;

  @override
  List<String> effortCandidates({
    required String model,
    AppProviderConfig? provider,
  }) => const ['low'];

  @override
  Future<void> refreshModelCatalog({
    required String providerId,
    AppProviderConfig? provider,
    String? executable,
    bool forceRefresh = false,
  }) async {
    refreshCalls++;
    lastProvider = provider;
    lastProviderId = providerId;
    lastForceRefresh = forceRefresh;
    final gate = refreshGate;
    if (gate != null) await gate.future;
    candidates = ['model-a', 'model-b'];
    updates.notifyListeners();
  }

  @override
  List<ProviderModelGroup> modelGroups({
    required AppProviderConfig provider,
    required String currentModel,
  }) => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDefinition implements TestCliTool {
  _FakeDefinition(this.capability);

  final ProviderCapability capability;

  @override
  AgentId get id => const AgentId('claude');

  @override
  bool get isLaunchSupported => true;

  @override
  Iterable<AgentCapability> get capabilities => [capability];
}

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

  testWidgets('refresh row keeps the menu open and forces a refresh', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final capability = _FakeRefreshableCapability();
    final catalog = TestAgentCatalog()..register(_FakeDefinition(capability));
    final providerCubit = _MockAppProviderCubit();
    when(() => providerCubit.state).thenReturn(
      AppProviderState(
        providersByCli: {
          const AgentId('claude'): [
            const AppProviderConfig(
              id: 'deepseek-id',
              cli: AgentId('claude'),
              name: 'DeepSeek',
            ),
          ],
        },
      ),
    );
    when(
      () => providerCubit.stream,
    ).thenAnswer((_) => const Stream<AppProviderState>.empty());
    final colorScheme = ColorScheme.fromSeed(seedColor: Colors.blue);

    await tester.pumpWidget(
      BlocProvider<AppProviderCubit>.value(
        value: providerCubit,
        child: AgentCatalogScope(
          registry: catalog,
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

    await tester.tap(find.text('Use preset'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DeepSeek'));
    await tester.pumpAndSettle();
    expect(capability.refreshCalls, 1);
    expect(capability.lastForceRefresh, isFalse);

    capability.refreshGate = Completer<void>();
    await tester.tap(find.text('Refresh models'));
    await tester.pump();
    expect(capability.refreshCalls, 2);
    expect(capability.lastForceRefresh, isTrue);
    expect(find.text('Loading models…'), findsOneWidget);
    expect(find.text('DeepSeek'), findsOneWidget);

    capability.refreshGate!.complete();
    capability.refreshGate = null;
    await tester.pumpAndSettle();
    expect(find.text('Refresh models'), findsOneWidget);
  });
}
