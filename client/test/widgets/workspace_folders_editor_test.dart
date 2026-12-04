import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/ssh_profile_repository.dart';
import 'package:teampilot/services/storage/home_target_controller.dart';
import 'package:teampilot/services/storage/runtime_target_registry.dart';
import 'package:teampilot/services/storage/targets_repository.dart';
import 'package:teampilot/widgets/workspace_folders_editor.dart';

import '../support/in_memory_filesystem.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

Future<HomeTargetController> _controllerWithSshProfiles(
  List<SshProfile> profiles,
) async {
  const root = '/tp-test-editor';
  final sshRepo = SshProfileRepository(
    rootDir: root,
    fs: InMemoryFilesystem(),
    storage: fakeHomeStorage(),
  );
  for (final p in profiles) {
    await sshRepo.save(p);
  }
  return HomeTargetController(
    registry: RuntimeTargetRegistry(
      repo: TargetsRepository(rootDir: root, fs: InMemoryFilesystem()),
      sshProfileRepo: sshRepo,
      isWindows: false,
      isAndroid: false,
    ),
    current: RuntimeTarget.local,
    switchTo: (_) async {},
  );
}

Future<void> _pumpEditor(
  WidgetTester tester, {
  required HomeTargetController controller,
  required List<WorkspaceFolder> folders,
  bool lockTargets = false,
  Set<String> deadTargetIds = const {},
  ValueChanged<String>? onRemapDeadTarget,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: appLocalizationsSupportedLocales,
      home: RepositoryProvider<HomeTargetController>.value(
        value: controller,
        child: Scaffold(
          body: WorkspaceFoldersEditor(
            folders: folders,
            lockTargets: lockTargets,
            deadTargetIds: deadTargetIds,
            onRemapDeadTarget: onRemapDeadTarget,
            onChanged: (_) {},
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump();
}

void main() {
  final serverA = SshProfile(
    id: 'p1',
    name: 'Server A',
    host: '10.0.0.1',
    username: 'root',
  );
  final serverB = SshProfile(
    id: 'p2',
    name: 'Server B',
    host: '10.0.0.2',
    username: 'root',
  );

  testWidgets('locked editor hides Change and Add-on-another-machine', (
    tester,
  ) async {
    final controller = await _controllerWithSshProfiles([serverA, serverB]);
    await _pumpEditor(
      tester,
      controller: controller,
      folders: const [WorkspaceFolder(path: '/proj')],
      lockTargets: true,
    );

    final l10n = await const AppLocalizationsCompatDelegate().load(
      const Locale('en'),
    );
    expect(find.text(l10n.workspace.foldersChangeTarget), findsNothing);
    expect(find.text(l10n.workspace.foldersAddOnAnotherMachine), findsNothing);
    // The row target chip is a plain label when locked, not a TextButton.
    expect(find.widgetWithText(TextButton, 'This device'), findsNothing);
  });

  testWidgets('no unused machine candidates hides Add-on-another-machine', (
    tester,
  ) async {
    final controller = await _controllerWithSshProfiles(const []);
    await _pumpEditor(
      tester,
      controller: controller,
      folders: const [WorkspaceFolder(path: '/proj')],
    );

    final l10n = await const AppLocalizationsCompatDelegate().load(
      const Locale('en'),
    );
    expect(find.text(l10n.workspace.foldersAddOnAnotherMachine), findsNothing);
  });

  testWidgets('unlocked editor shows Change; group picker lists all machines', (
    tester,
  ) async {
    final controller = await _controllerWithSshProfiles([serverA, serverB]);
    await _pumpEditor(
      tester,
      controller: controller,
      folders: const [WorkspaceFolder(path: '/proj')],
    );

    final l10n = await const AppLocalizationsCompatDelegate().load(
      const Locale('en'),
    );
    expect(find.text(l10n.workspace.foldersChangeTarget), findsOneWidget);

    await tester.tap(find.text(l10n.workspace.foldersChangeTarget));
    await tester.pumpAndSettle();
    expect(find.text(l10n.workspace.foldersPickTarget), findsOneWidget);
    final dialog = find.byType(TpDialog);
    expect(
      find.descendant(of: dialog, matching: find.text('This device')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('Server A')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('Server B')),
      findsOneWidget,
    );
  });

  testWidgets('Add on another machine picker lists unused machines only', (
    tester,
  ) async {
    final controller = await _controllerWithSshProfiles([serverA, serverB]);
    await _pumpEditor(
      tester,
      controller: controller,
      folders: const [WorkspaceFolder(path: '/proj')],
    );

    final l10n = await const AppLocalizationsCompatDelegate().load(
      const Locale('en'),
    );
    await tester.tap(find.text(l10n.workspace.foldersAddOnAnotherMachine));
    await tester.pumpAndSettle();
    final dialog = find.byType(TpDialog);
    expect(
      find.descendant(of: dialog, matching: find.text('Server A')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('Server B')),
      findsOneWidget,
    );
    // 'This device' is already used by /proj, so it is not a candidate.
    expect(
      find.descendant(of: dialog, matching: find.text('This device')),
      findsNothing,
    );
  });

  testWidgets('mixed workspace is not locked', (tester) async {
    final controller = await _controllerWithSshProfiles([serverA, serverB]);
    await _pumpEditor(
      tester,
      controller: controller,
      folders: const [
        WorkspaceFolder(path: '/local'),
        WorkspaceFolder(path: '/remote', targetId: 'ssh:p1'),
      ],
    );

    final l10n = await const AppLocalizationsCompatDelegate().load(
      const Locale('en'),
    );
    expect(find.text(l10n.workspace.foldersChangeTarget), findsNWidgets(2));
    expect(
      find.text(l10n.workspace.foldersAddOnAnotherMachine),
      findsOneWidget,
    );
  });

  testWidgets('card header wraps actions instead of overflowing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = await _controllerWithSshProfiles([serverA, serverB]);
    await _pumpEditor(
      tester,
      controller: controller,
      folders: const [
        WorkspaceFolder(path: '/local'),
        WorkspaceFolder(path: '/remote', targetId: 'ssh:gone'),
      ],
      deadTargetIds: const {'ssh:gone'},
      onRemapDeadTarget: (_) {},
    );

    final l10n = await const AppLocalizationsCompatDelegate().load(
      const Locale('en'),
    );
    expect(find.text(l10n.workspace.deadTargetBadge), findsOneWidget);
    expect(find.text(l10n.workspace.deadTargetRemap), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
