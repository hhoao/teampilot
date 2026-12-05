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
import 'package:teampilot/pages/home_workspace/workspace/workspace_chat_landing.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/services/commands/command_bus.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_draft.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_draft_cache.dart';
import 'package:teampilot/theme/app_theme.dart';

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
  setUp(() {
    setUpTestAppStorage();
    composeDraftCache.clear();
  });
  tearDown(() {
    composeDraftCache.clear();
    tearDownTestAppStorage();
  });

  testWidgets(
    'initialText takes precedence over a cached draft and refreshes in place',
    (tester) async {
      const seed = 'Selected context\n\n';
      final workspace = Workspace(workspaceId: 'workspace-1', createdAt: 1);
      final chatCubit = _MockChatCubit();
      final appProviderCubit = _MockAppProviderCubit();
      final cliPresetsCubit = _MockCliPresetsCubit();
      final launchProfileCubit = _MockLaunchProfileCubit();
      final pluginCubit = _MockPluginCubit();
      final sessionPreferencesCubit = _MockSessionPreferencesCubit();
      final skillCubit = _MockSkillCubit();
      final worktreeCubit = _MockWorktreeCubit();

      _stubCubit(chatCubit, ChatState(workspaces: [workspace]));

      _stubCubit(appProviderCubit, const AppProviderState());
      _stubCubit(cliPresetsCubit, const CliPresetsState());
      _stubCubit(launchProfileCubit, const LaunchProfileState());
      _stubCubit(pluginCubit, const PluginState());
      _stubCubit(sessionPreferencesCubit, SessionPreferencesState());
      _stubCubit(skillCubit, const SkillState());
      _stubCubit(worktreeCubit, const WorktreeState());
      when(() => worktreeCubit.worktreesForProject(any())).thenReturn(const []);

      Widget landing(
        String? initialText, {
        int initialTextRevision = 0,
        String? referencedSessionId,
      }) {
        final theme = buildDarkTheme();
        return MultiRepositoryProvider(
          providers: [
            RepositoryProvider<CommandBus>(create: (_) => CommandBus()),
          ],
          child: MultiBlocProvider(
            providers: [
              RepositoryProvider<HomeStorage>.value(value: testHomeStorage),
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
                  data: TpThemeData.fromColorScheme(
                    theme.colorScheme,
                    scale: 1,
                  ),
                  child: Scaffold(
                    body: WorkspaceChatLanding(
                      workspace: workspace,
                      initialText: initialText,
                      initialTextRevision: initialTextRevision,
                      referencedSessionId: referencedSessionId,
                      onSubmit: (_, _) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }

      composeDraftCache.setLandingDraft(
        workspace.workspaceId,
        ComposeDraft(text: 'old draft'),
      );

      await tester.pumpWidget(
        landing(
          seed,
          initialTextRevision: 1,
          referencedSessionId: 'deleted-reference',
        ),
      );
      await tester.pumpAndSettle();

      ExtendedTextField field() => composeFieldWidget(tester);
      expect(field().controller!.text, seed);
      expect(field().controller!.selection.baseOffset, seed.length);
      expect(
        composeDraftCache.landingDraft(workspace.workspaceId)?.text,
        'old draft',
      );

      await tester.pumpWidget(
        landing('replacement', referencedSessionId: 'deleted-reference'),
      );
      await tester.pump();

      expect(field().controller!.text, 'replacement');
      expect(
        composeDraftCache.landingDraft(workspace.workspaceId)?.text,
        'old draft',
      );

      await tester.pumpWidget(landing(null, initialTextRevision: 2));
      await tester.pump();

      expect(field().controller!.text, isEmpty);
      expect(
        composeDraftCache.landingDraft(workspace.workspaceId)?.text,
        'old draft',
      );

      await enterComposeText(tester, 'user draft');
      await tester.pumpWidget(
        landing(
          'replacement',
          initialTextRevision: 3,
          referencedSessionId: 'deleted-reference',
        ),
      );
      await tester.pump();

      expect(field().controller!.text, 'replacement');

      await enterComposeText(tester, 'user edit');
      await tester.pumpWidget(landing(null, initialTextRevision: 4));
      await tester.pump();

      expect(field().controller!.text, 'user edit');
    },
  );
}
