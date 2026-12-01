import 'package:teampilot_common/agent_id.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/pages/chat/session_chat_compose_section.dart';
import 'package:teampilot/pages/home_workspace/workspace/config/cli_preset_provider_navigation.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_chat_landing_palette.dart';
import 'package:teampilot/widgets/compose/compose_model_preset_chip.dart';
import 'package:teampilot/widgets/compose/compose_menu_chip.dart';
import 'package:teampilot/widgets/compose/compose_permission_chip.dart';

class _MockAppProviderCubit extends Mock implements AppProviderCubit {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('buildComposeModelCascadeMenuSpecs', () {
    CliPreset preset(String id, String name) => CliPreset(
      id: id,
      name: name,
      cli: AgentId('claude'),
      provider: 'p',
      model: 'm',
      createdAt: 0,
      updatedAt: 0,
    );

    List<TpActionMenuSpec> buildSpecs({
      required List<CliPreset> presets,
      String? selectedPresetId,
      String? providerConfigLabel,
    }) {
      return buildComposeModelCascadeMenuSpecs(
        presets: presets,
        selectedPresetId: selectedPresetId,
        emptyHintLabel: 'No presets',
        emptyProvidersLabel: 'No providers configured',
        presetsLabel: 'Presets',
        defaultEffortLabel: 'Default',
        customModelIdLabel: 'Custom model ID…',
        noModelsLabel: 'No model catalog',
        savePresetLabel: 'Save as preset',
        managePresetsLabel: 'Manage',
        providerConfigLabel: providerConfigLabel,
        cliGroups: const [],
        groupByCli: false,
      );
    }

    test('marks selected preset and orders savePreset before manage', () {
      final specs = buildSpecs(
        presets: [preset('a', 'Alpha'), preset('b', 'Beta')],
        selectedPresetId: 'b',
      );

      expect(specs.first.isSubmenu, isTrue);
      expect(specs.first.label, 'Presets');
      final presetRows = specs.first.children!.single.scrollChildren!;
      expect(presetRows.first.isDivider, isFalse);
      expect(presetRows[0].label, 'Alpha');
      expect(presetRows[0].selected, isFalse);
      expect(presetRows[0].iconWidget, isNotNull);
      expect(presetRows[1].selected, isTrue);
      expect(presetRows[1].iconWidget, isNotNull);

      final values = specs.map((s) => s.value).toList();
      expect(values, contains(ComposeModelPresetChipAction.savePreset));
      expect(values, contains(ComposeModelPresetChipAction.manage));
      expect(
        values.indexOf(ComposeModelPresetChipAction.savePreset),
        lessThan(values.indexOf(ComposeModelPresetChipAction.manage)),
      );
    });

    test('empty list shows disabled hint and keeps bottom actions', () {
      final specs = buildSpecs(presets: const [], selectedPresetId: null);

      expect(specs.first.enabled, isFalse);
      expect(specs.first.label, 'No presets');
      expect(specs.first.icon, Icons.terminal_outlined);

      final values = specs.map((s) => s.value).toList();
      expect(values, contains(ComposeModelPresetChipAction.savePreset));
      expect(values, contains(ComposeModelPresetChipAction.manage));
      expect(
        values.indexOf(ComposeModelPresetChipAction.savePreset),
        lessThan(values.indexOf(ComposeModelPresetChipAction.manage)),
      );
    });
    test('provider configuration follows the preset management action', () {
      final specs = buildSpecs(
        presets: [preset('a', 'Alpha')],
        selectedPresetId: 'a',
        providerConfigLabel: 'Provider configuration',
      );

      final values = specs.map((s) => s.value).toList();
      expect(values.last, ComposeModelPresetChipAction.configureProviders);
      expect(
        values.indexOf(ComposeModelPresetChipAction.configureProviders),
        greaterThan(values.indexOf(ComposeModelPresetChipAction.manage)),
      );
      expect(specs.last.label, 'Provider configuration');
      expect(specs.last.icon, Icons.settings_outlined);
    });

    testWidgets('provider configuration menu row emits its action', (
      tester,
    ) async {
      Object? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ComposeMenuChip(
              palette: WorkspaceChatLandingPalette(ThemeData().colorScheme),
              icon: Icons.terminal_outlined,
              label: 'Alpha',
              specs: buildSpecs(
                presets: [preset('a', 'Alpha')],
                selectedPresetId: 'a',
                providerConfigLabel: 'Provider configuration',
              ),
              onSelected: (value) => selected = value,
            ),
          ),
        ),
      );

      await tester.tap(find.text('Alpha'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Provider configuration'));
      await tester.pumpAndSettle();

      expect(selected, ComposeModelPresetChipAction.configureProviders);
    });

    testWidgets('provider configuration opens the desktop providers page', (
      tester,
    ) async {
      const cli = AgentId('codex');
      final providerCubit = _MockAppProviderCubit();
      when(() => providerCubit.state).thenReturn(const AppProviderState());
      when(() => providerCubit.stream).thenAnswer((_) => Stream.empty());
      when(() => providerCubit.setSelectedCli(cli)).thenAnswer((_) async {});
      addTearDown(
        () => verify(() => providerCubit.setSelectedCli(cli)).called(1),
      );
      final router = GoRouter(
        initialLocation: '/home-v2',
        routes: [
          GoRoute(
            path: '/home-v2',
            builder: (context, state) {
              if (state.uri.queryParameters['global'] == 'providers') {
                return const Scaffold(body: Text('Providers'));
              }
              return Scaffold(
                body: Builder(
                  builder: (context) => ComposeMenuChip(
                    palette: WorkspaceChatLandingPalette(
                      Theme.of(context).colorScheme,
                    ),
                    icon: Icons.terminal_outlined,
                    label: 'Codex',
                    specs: [
                      TpActionMenuSpec.submenu(
                        label: 'Launch configuration',
                        children: buildSpecs(
                          presets: const [],
                          selectedPresetId: null,
                          providerConfigLabel: 'Provider configuration',
                        ),
                      ),
                    ],
                    onSelected: (value) {
                      if (value ==
                          ComposeModelPresetChipAction.configureProviders) {
                        openCliPresetProviderConfig(context, cli: cli);
                      }
                    },
                  ),
                ),
              );
            },
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        BlocProvider<AppProviderCubit>.value(
          value: providerCubit,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Codex'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Launch configuration'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Provider configuration'));
      await tester.pumpAndSettle();

      expect(
        router.routerDelegate.currentConfiguration.uri.toString(),
        '/home-v2?global=providers',
      );
      expect(find.text('Provider configuration'), findsNothing);
      expect(find.text('Codex'), findsNothing);
      expect(find.text('Providers'), findsOneWidget);
    });
  });

  group('teamPresetMenuSpecs', () {
    testWidgets('preset rows are followed by provider configuration', (
      tester,
    ) async {
      List<TpActionMenuSpec> specs = const [];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          home: Builder(
            builder: (context) {
              specs = SessionChatComposeSection.teamPresetMenuSpecs(
                context: context,
                presets: [
                  CliPreset(
                    id: 'a',
                    name: 'Alpha',
                    cli: AgentId('claude'),
                    provider: 'p',
                    model: 'm',
                    createdAt: 0,
                    updatedAt: 0,
                  ),
                  CliPreset(
                    id: 'b',
                    name: 'Beta',
                    cli: AgentId('claude'),
                    provider: 'p',
                    model: 'm',
                    createdAt: 0,
                    updatedAt: 0,
                  ),
                ],
                selectedPresetId: 'b',
                emptyHintLabel: 'No presets',
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(specs.map((s) => s.value), [
        'a',
        'b',
        null,
        ComposeModelPresetChipAction.configureProviders,
      ]);
      expect(specs[1].selected, isTrue);
      expect(specs[0].iconWidget, isNotNull);
      expect(specs[2].isDivider, isTrue);
      expect(specs[3].label, 'Provider configuration');
      expect(specs[3].icon, Icons.settings_outlined);
      expect(specs[3].isDivider, isFalse);
      expect(specs[3].isSubmenu, isFalse);
    });

    testWidgets('empty presets keep the hint and provider configuration', (
      tester,
    ) async {
      List<TpActionMenuSpec> specs = const [];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          home: Builder(
            builder: (context) {
              specs = SessionChatComposeSection.teamPresetMenuSpecs(
                context: context,
                presets: const [],
                selectedPresetId: null,
                emptyHintLabel: 'No presets',
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(specs, hasLength(2));
      expect(specs.first.enabled, isFalse);
      expect(specs.first.label, 'No presets');
      expect(specs.first.isSubmenu, isFalse);
      expect(specs.last.value, ComposeModelPresetChipAction.configureProviders);
    });
  });

  group('ComposePermissionChip', () {
    testWidgets('configurable policies still emit a selected policy', (
      tester,
    ) async {
      LaunchSecurityPolicy? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ComposePermissionChip(
                palette: WorkspaceChatLandingPalette(
                  Theme.of(context).colorScheme,
                ),
                supportedPolicies: Set.unmodifiable({
                  LaunchSecurityPolicy.cliDefault,
                  LaunchSecurityPolicy.askReadOnlyTrusted,
                }),
                launchSecurityPolicy: LaunchSecurityPolicy.cliDefault,
                defaultLabel: 'Default',
                fullAccessLabel: 'Full access',
                askReadOnlyLabel: 'Ask read-only',
                onSelected: (value) => selected = value,
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Default'));
      await tester.pumpAndSettle();
      expect(find.text('Full access'), findsNothing);
      await tester.tap(find.text('Ask read-only'));
      await tester.pumpAndSettle();

      expect(selected, LaunchSecurityPolicy.askReadOnlyTrusted);
    });

    testWidgets('shows default label and forwards bool selection', (
      tester,
    ) async {
      LaunchSecurityPolicy? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                final palette = WorkspaceChatLandingPalette(
                  Theme.of(context).colorScheme,
                );
                return ComposePermissionChip(
                  palette: palette,
                  supportedPolicies: Set.unmodifiable({
                    LaunchSecurityPolicy.cliDefault,
                    LaunchSecurityPolicy.fullAccess,
                  }),
                  launchSecurityPolicy: LaunchSecurityPolicy.cliDefault,
                  defaultLabel: 'Default',
                  fullAccessLabel: 'Full access',
                  onSelected: (value) => selected = value,
                );
              },
            ),
          ),
        ),
      );

      expect(find.text('Default'), findsOneWidget);

      await tester.tap(find.text('Default'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Full access'));
      await tester.pumpAndSettle();

      expect(selected, LaunchSecurityPolicy.fullAccess);
    });

    testWidgets(
      'selects the first rendered policy when the selected optional label is missing',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  final palette = WorkspaceChatLandingPalette(
                    Theme.of(context).colorScheme,
                  );
                  return ComposePermissionChip(
                    palette: palette,
                    supportedPolicies: Set.unmodifiable({
                      LaunchSecurityPolicy.askReadOnlyTrusted,
                      LaunchSecurityPolicy.fullAccess,
                    }),
                    launchSecurityPolicy:
                        LaunchSecurityPolicy.askReadOnlyTrusted,
                    defaultLabel: 'Default',
                    fullAccessLabel: 'Full access',
                    onSelected: (_) {},
                  );
                },
              ),
            ),
          ),
        );

        await tester.tap(find.text('Full access'));
        await tester.pumpAndSettle();

        expect(find.text('Full access'), findsNWidgets(2));
        expect(find.byIcon(Icons.check), findsOneWidget);
      },
    );

    testWidgets('preserves an intermediate normalized policy', (tester) async {
      LaunchSecurityPolicy? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                final palette = WorkspaceChatLandingPalette(
                  Theme.of(context).colorScheme,
                );
                return ComposePermissionChip(
                  palette: palette,
                  supportedPolicies: Set.unmodifiable({
                    LaunchSecurityPolicy.askReadOnlyTrusted,
                    LaunchSecurityPolicy.autoApproveWorkspaceWriteTrusted,
                  }),
                  launchSecurityPolicy: LaunchSecurityPolicy.askReadOnlyTrusted,
                  defaultLabel: 'Default',
                  fullAccessLabel: 'Full access',
                  askReadOnlyLabel: 'Ask / read-only / trusted hooks',
                  autoApproveWorkspaceWriteLabel:
                      'Auto-approve / workspace write / trusted hooks',
                  customLabel: 'Custom policy',
                  onSelected: (value) => selected = value,
                );
              },
            ),
          ),
        ),
      );

      expect(find.text('Ask / read-only / trusted hooks'), findsOneWidget);
      await tester.tap(find.text('Ask / read-only / trusted hooks'));
      await tester.pumpAndSettle();
      expect(
        find.text('Auto-approve / workspace write / trusted hooks'),
        findsOneWidget,
      );
      await tester.tap(
        find.text('Auto-approve / workspace write / trusted hooks'),
      );
      await tester.pumpAndSettle();

      expect(selected, LaunchSecurityPolicy.autoApproveWorkspaceWriteTrusted);
    });

    testWidgets(
      'ask + fullAccess shows Ask and selecting Full access fires onSelected',
      (tester) async {
        LaunchSecurityPolicy? selected;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ComposePermissionChip(
                  palette: WorkspaceChatLandingPalette(
                    Theme.of(context).colorScheme,
                  ),
                  supportedPolicies: Set.unmodifiable({
                    LaunchSecurityPolicy.ask,
                    LaunchSecurityPolicy.fullAccess,
                  }),
                  launchSecurityPolicy: LaunchSecurityPolicy.ask,
                  defaultLabel: 'Default',
                  askLabel: 'Ask',
                  fullAccessLabel: 'Full access',
                  onSelected: (value) => selected = value,
                ),
              ),
            ),
          ),
        );

        expect(find.text('Ask'), findsOneWidget);

        await tester.tap(find.text('Ask'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Full access'));
        await tester.pumpAndSettle();

        expect(selected, LaunchSecurityPolicy.fullAccess);
      },
    );
  });
}
