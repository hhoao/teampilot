import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/session_preferences_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/pages/config/session_config_section.dart';
import 'package:teampilot/repositories/session_preferences_repository.dart';
import 'package:teampilot/repositories/ssh_profile_repository.dart';
import 'package:teampilot/services/app/connection_mode_service.dart';
import 'package:teampilot/services/host/host_interactive_shell.dart';
import 'package:teampilot/services/storage/home_target_controller.dart';
import 'package:teampilot/services/storage/runtime_target_registry.dart';
import 'package:teampilot/services/storage/targets_repository.dart';

import '../../support/in_memory_filesystem.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('default terminal dropdown persists the selected shell', (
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
      current: () => RuntimeTarget(id: currentId, label: currentId),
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

    final row = find.ancestor(
      of: find.text('Default terminal'),
      matching: find.byType(TpPreferenceRow),
    );
    expect(row, findsOneWidget);
    final select = find.descendant(
      of: row,
      matching: find.byType(TpCompactSelect<String>),
    );
    expect(select, findsOneWidget);

    final shells = HostInteractiveShell.discoverSpecs();
    expect(shells, isNotEmpty);

    await tester.ensureVisible(select);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: row, matching: find.byType(TpSelect<String>)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(shells.first.menuLabel).last);
    await tester.pumpAndSettle();

    expect(
      cubit.state.preferences.defaultTerminalShellPath,
      shells.first.executable,
    );
  });
}
