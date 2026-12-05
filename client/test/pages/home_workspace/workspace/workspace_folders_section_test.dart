import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/pages/home_workspace/workspace/config/workspace_folders_section.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/repositories/ssh_profile_repository.dart';
import 'package:teampilot/services/storage/home_target_controller.dart';

import '../../../support/test_home_target_controller.dart';
import '../../../support/post_frame_test_harness.dart';
import '../../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

void main() {
  testWidgets(
    'WorkspaceFoldersSection renders folder rows with target catalog',
    (tester) async {
      await tester.runAsync(() async {
        final tmp = await Directory.systemTemp.createTemp('ws_folders_');
        addTearDown(() => tmp.deleteSync(recursive: true));

        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: fakeHomeStorage(),
        );
        final ws = await repo.createWorkspace([
          const WorkspaceFolder(path: '/proj'),
        ]);
        final chat = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'flashskyai',
          automationRepository: testAutomationRepository(),
          storage: fakeHomeStorage(),
        );
        addTearDown(chat.close);
        chat.ingestWorkspaceSessionSnapshot(
          workspaces: [ws],
          sessions: const [],
        );

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: appLocalizationsSupportedLocales,
            home: MultiRepositoryProvider(
              providers: [
                RepositoryProvider<HomeTargetController>.value(
                  value: testHomeTargetController(),
                ),
                RepositoryProvider<SshProfileRepository>.value(
                  value: testSshProfileRepository(),
                ),
                RepositoryProvider<SshProfileRepository>.value(
                  value: testSshProfileRepository(),
                ),
                RepositoryProvider<SessionRepository>.value(value: repo),
              ],
              child: BlocProvider<ChatCubit>.value(
                value: chat,
                child: Scaffold(
                  body: SingleChildScrollView(
                    child: WorkspaceFoldersSection(workspace: ws),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();

        final l10n = await const AppLocalizationsCompatDelegate().load(
          const Locale('en'),
        );
        expect(find.text(l10n.workspace.foldersSectionTitle), findsOneWidget);
        expect(find.text('This device'), findsOneWidget);
        expect(find.text(l10n.addWorkspaceDirectory), findsOneWidget);
      });
    },
  );
}
