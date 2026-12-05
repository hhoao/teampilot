import 'package:extended_text_field/extended_text_field.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/cli_presets_cubit.dart';
import 'package:teampilot/cubits/launch_profile_cubit.dart';
import 'package:teampilot/cubits/plugin_cubit.dart';
import 'package:teampilot/cubits/session_preferences_cubit.dart';
import 'package:teampilot/cubits/skill_cubit.dart';
import 'package:teampilot/cubits/worktree_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/pages/home_workspace/workspace/unbound_compose_body.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_chat_landing.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_landing_selectors.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/services/commands/command_bus.dart';
import 'package:teampilot/theme/app_theme.dart';
import 'package:teampilot/utils/ui/app_keys.dart';
import 'package:teampilot/widgets/compose/workspace_compose_card.dart';
import 'package:teampilot/widgets/compose/compose_permission_chip.dart';

import '../../../support/post_frame_test_harness.dart';
import '../../../support/compose_field_test_utils.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

class _MockChatCubit extends Mock implements ChatCubit {}

class _MockAppProviderCubit extends Mock implements AppProviderCubit {}

class _MockCliPresetsCubit extends Mock implements CliPresetsCubit {}

class _MockLaunchProfileCubit extends Mock implements LaunchProfileCubit {}

class _MockPluginCubit extends Mock implements PluginCubit {}

class _MockSessionPreferencesCubit extends Mock
    implements SessionPreferencesCubit {}

class _MockSkillCubit extends Mock implements SkillCubit {}

class _MockWorktreeCubit extends Mock implements WorktreeCubit {}

void _stubCubit<TState>(Cubit<TState> cubit, TState state) {
  when(() => cubit.state).thenReturn(state);
  when(() => cubit.stream).thenAnswer((_) => Stream<TState>.empty());
}

void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  Future<List<int>> pumpLanding(
    WidgetTester tester, {
    bool showBackButton = true,
    int landingFocusRevision = 0,
  }) async {
    final workspace = Workspace(workspaceId: 'workspace-1', createdAt: 1);
    final chatCubit = _MockChatCubit();
    final appProviderCubit = _MockAppProviderCubit();
    final cliPresetsCubit = _MockCliPresetsCubit();
    final launchProfileCubit = _MockLaunchProfileCubit();
    final pluginCubit = _MockPluginCubit();
    final sessionPreferencesCubit = _MockSessionPreferencesCubit();
    final skillCubit = _MockSkillCubit();
    final worktreeCubit = _MockWorktreeCubit();
    final backTaps = <int>[];

    _stubCubit(chatCubit, ChatState(workspaces: [workspace]));
    _stubCubit(appProviderCubit, const AppProviderState());
    _stubCubit(cliPresetsCubit, const CliPresetsState());
    _stubCubit(launchProfileCubit, const LaunchProfileState());
    _stubCubit(pluginCubit, const PluginState());
    _stubCubit(sessionPreferencesCubit, SessionPreferencesState());
    _stubCubit(skillCubit, const SkillState());
    _stubCubit(worktreeCubit, const WorktreeState());
    when(() => worktreeCubit.worktreesForProject(any())).thenReturn(const []);
    when(() => chatCubit.remoteCliReadiness).thenReturn(null);

    final theme = buildDarkTheme();
    await tester.pumpWidget(
      MultiRepositoryProvider(
        providers: [
          RepositoryProvider<CommandBus>(create: (_) => CommandBus()),
          RepositoryProvider<HomeStorage>.value(value: testHomeStorage),
        ],
        child: MultiBlocProvider(
          providers: [
            BlocProvider<ChatCubit>.value(value: chatCubit),
            BlocProvider<AppProviderCubit>.value(value: appProviderCubit),
            BlocProvider<CliPresetsCubit>.value(value: cliPresetsCubit),
            BlocProvider<LaunchProfileCubit>.value(value: launchProfileCubit),
            BlocProvider<PluginCubit>.value(value: pluginCubit),
            BlocProvider<SessionPreferencesCubit>.value(
              value: sessionPreferencesCubit,
            ),
            BlocProvider<SkillCubit>.value(value: skillCubit),
            BlocProvider<WorktreeCubit>.value(value: worktreeCubit),
          ],
          child: AgentCatalogScope(
            registry: AgentCatalog.instance,
            child: MaterialApp(
              theme: theme,
              localizationsDelegates: appLocalizationsDelegates,
              supportedLocales: appLocalizationsSupportedLocales,
              home: TpTheme(
                data: TpThemeData.fromColorScheme(theme.colorScheme, scale: 1),
                child: Scaffold(
                  body: WorkspaceChatLanding(
                    workspace: workspace,
                    showBackButton: showBackButton,
                    landingFocusRevision: landingFocusRevision,
                    onBack: () => backTaps.add(1),
                    onSubmit: (_, _) {},
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    return backTaps;
  }

  testWidgets('Landing page chrome shows back + header row + compose', (
    tester,
  ) async {
    await pumpLanding(tester);
    expect(find.byKey(AppKeys.workspaceChatLandingBackButton), findsOneWidget);
    expect(find.byType(WorkspaceLandingHeaderRow), findsOneWidget);
    expect(find.byType(WorkspaceComposeCard), findsOneWidget);
    expect(find.byType(ComposePermissionChip), findsNothing);
    expect(
      find.descendant(
        of: find.byType(WorkspaceComposeCard),
        matching: find.byIcon(Icons.add),
      ),
      findsOneWidget,
    );
  });

  testWidgets('landing without a back context hides the back control', (
    tester,
  ) async {
    // Without a restorable workbench tab the landing IS the start page.
    await pumpLanding(tester, showBackButton: false);
    expect(find.byKey(AppKeys.workspaceChatLandingBackButton), findsNothing);
  });

  testWidgets('back control invokes the host exit callback', (tester) async {
    final backTaps = await pumpLanding(tester);

    await tester.tap(find.byKey(AppKeys.workspaceChatLandingBackButton));
    await tester.pump();

    expect(backTaps, [1]);
  });

  testWidgets('narrow landing back left edge respects mobile leading inset', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await pumpLanding(tester);

    final back = find.byKey(AppKeys.workspaceChatLandingBackButton);
    expect(back, findsOneWidget);
    expect(
      tester.getRect(back).left,
      greaterThanOrEqualTo(TpMobileChrome.leadingInset),
    );
  });

  testWidgets('explicit landing entry focuses the compose field', (
    tester,
  ) async {
    await pumpLanding(tester, landingFocusRevision: 1);
    await tester.pump();

    final editable = tester.widget<ExtendedEditableText>(
      find.byType(ExtendedEditableText).first,
    );
    expect(
      editable.focusNode.hasFocus,
      isTrue,
      reason: 'New Conversation should leave the caret in the composer',
    );
  });

  testWidgets('workspace start page does not steal focus', (tester) async {
    await pumpLanding(tester);
    await tester.pump();

    final editable = tester.widget<ExtendedEditableText>(
      find.byType(ExtendedEditableText).first,
    );
    expect(editable.focusNode.hasFocus, isFalse);
  });

  testWidgets('landing compose typing does not rebuild UnboundComposeBody', (
    tester,
  ) async {
    await pumpLanding(tester);

    var bodyRebuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is UnboundComposeBody) bodyRebuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    await enterComposeText(tester, 'hello');
    await tester.pump();

    expect(
      bodyRebuilds,
      0,
      reason: 'keystrokes must not setState the landing compose body',
    );
    expect(find.byIcon(Icons.arrow_upward_rounded), findsOneWidget);
  });
}
