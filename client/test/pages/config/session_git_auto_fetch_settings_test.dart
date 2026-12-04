import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/session_preferences_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/pages/config/session_config_section.dart';
import 'package:teampilot/repositories/session_preferences_repository.dart';
import 'package:teampilot/repositories/ssh_profile_repository.dart';
import 'package:teampilot/services/app/connection_mode_service.dart';
import 'package:teampilot/services/storage/home_target_controller.dart';
import 'package:teampilot/services/storage/runtime_target_registry.dart';
import 'package:teampilot/services/storage/targets_repository.dart';

import '../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('auto-fetch switch toggles and interval dropdown persists', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final cubit = SessionPreferencesCubit(
      cliToolRegistry: AgentCatalog.instance,
      repository: SessionPreferencesRepository(prefs),
    );
    addTearDown(cubit.close);
    await cubit.load();

    final fs = InMemoryFilesystem();
    const root = '/tp';
    var currentId = 'local';
    final controller = HomeTargetController(
      registry: RuntimeTargetRegistry(
        repo: TargetsRepository(rootDir: root, fs: fs),
        sshProfileRepo: SshProfileRepository(
          rootDir: root,
          fs: fs,
          storage: fakeHomeStorage(filesystem: fs, appDataRoot: root),
        ),
        isWindows: false,
        isAndroid: false,
      ),
      current: () => RuntimeTarget(id: currentId,
        label: currentId),
      switchTo: (id) async {
        currentId = id;
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        locale: const Locale('en'),
        home: MultiRepositoryProvider(
          providers: [
            RepositoryProvider<ConnectionModeService>(
              create: (_) => ConnectionModeService(
                defaultTargetResolver: RuntimeTarget.local,
                hasSshProfiles: () => false,
              ),
            ),
            RepositoryProvider<HomeTargetController>.value(value: controller),
          ],
          child: Scaffold(
            body: BlocProvider<SessionPreferencesCubit>.value(
              value: cubit,
              child: const SessionConfigWorkspace(showHeading: false),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Simple mode default: full access'), findsNothing);

    expect(cubit.state.preferences.gitAutoFetchEnabled, isTrue);
    expect(cubit.state.preferences.gitAutoFetchIntervalMinutes, 5);

    // Locate the switch via the row title (other switches exist on this page).
    final fetchRow = find.ancestor(
      of: find.text('Auto-fetch remote updates'),
      matching: find.byType(TpPreferenceRow),
    );
    expect(fetchRow, findsOneWidget);
    final fetchSwitch = find.descendant(
      of: fetchRow,
      matching: find.byType(Switch),
    );
    expect(fetchSwitch, findsOneWidget);

    await tester.ensureVisible(fetchSwitch);
    await tester.pumpAndSettle();
    await tester.tap(fetchSwitch);
    await tester.pumpAndSettle();
    expect(cubit.state.preferences.gitAutoFetchEnabled, isFalse);

    final intervalRow = find.ancestor(
      of: find.text('Auto-fetch interval (minutes)'),
      matching: find.byType(TpPreferenceRow),
    );
    expect(intervalRow, findsOneWidget);
    final intervalSelect = find.descendant(
      of: intervalRow,
      matching: find.byType(TpCompactSelect<int>),
    );
    expect(intervalSelect, findsOneWidget);

    await tester.ensureVisible(intervalSelect);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: intervalRow, matching: find.byType(TpSelect<int>)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Every 15 min').last);
    await tester.pumpAndSettle();
    expect(cubit.state.preferences.gitAutoFetchIntervalMinutes, 15);

    final horizontalScrollRow = find.ancestor(
      of: find.text('Horizontal scrolling'),
      matching: find.byType(TpPreferenceRow),
    );
    final horizontalScrollSwitch = find.descendant(
      of: horizontalScrollRow,
      matching: find.byType(Switch),
    );
    await tester.ensureVisible(horizontalScrollSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(horizontalScrollSwitch).value, isTrue);
    await tester.tap(horizontalScrollSwitch);
    await tester.pumpAndSettle();
    expect(cubit.state.preferences.gitChangesHorizontalScrollEnabled, isFalse);

    final reloaded = SessionPreferencesCubit(
      cliToolRegistry: AgentCatalog.instance,
      repository: SessionPreferencesRepository(prefs),
    );
    addTearDown(reloaded.close);
    await reloaded.load();
    expect(
      reloaded.state.preferences.gitChangesHorizontalScrollEnabled,
      isFalse,
    );
  });
}
