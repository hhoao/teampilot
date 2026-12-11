import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/cubits/session_preferences_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/l10n/l10n_compat.dart';
import 'package:teampilot/pages/llm_config/llm_config_workspace.dart';
import 'package:teampilot/repositories/session_preferences_repository.dart';
import 'package:teampilot/services/app/connection_mode_service.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/widgets/app_provider/app_provider_form_sheet.dart';
import 'package:teampilot/widgets/app_provider/app_provider_list_panel.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../support/in_memory_filesystem.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HomeStorage home;
  late AppProviderCubit appCubit;
  late SessionPreferencesCubit prefs;

  setUp(() async {
    AgentCatalog.instance.configureForTestWithNoopPorts();
    home = fakeHomeStorage();
    SharedPreferences.setMockInitialValues({});
    final store = await SharedPreferences.getInstance();
    prefs = SessionPreferencesCubit(
      cliToolRegistry: AgentCatalog.instance,
      repository: SessionPreferencesRepository(store),
    );
    await prefs.load();
    prefs.markLocalDiscoveryCompleted();
    appCubit = AppProviderCubit(
      storage: home,
      cliToolRegistry: AgentCatalog.instance,
      repository: createAppProviderRepository(
        linkedCredentialLookup: null,
        basePath: home.paths.basePath,
        storage: home,
      ),
    );
    await appCubit.setSelectedCli(const AgentId('claude'));
  });

  tearDown(() async {
    await appCubit.close();
    await prefs.close();
  });

  Widget wrap(Widget child) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider<HomeStorage>.value(value: home),
        RepositoryProvider<ConnectionModeService>(
          create: (_) => ConnectionModeService(
            defaultTargetResolver: RuntimeTarget.local,
            hasSshProfiles: () => false,
          ),
        ),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider<AppProviderCubit>.value(value: appCubit),
          BlocProvider<SessionPreferencesCubit>.value(value: prefs),
        ],
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizationsCompatDelegate(),
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: appLocalizationsSupportedLocales,
          home: AgentCatalogScope(
            registry: AgentCatalog.instance,
            child: Scaffold(body: child),
          ),
        ),
      ),
    );
  }

  testWidgets('android list empty state shows the gate', (tester) async {
    await tester.pumpWidget(
      wrap(
        AppProviderListPanel(
          hubStyle: true,
          onSelect: (_) {},
          onAdd: () {},
          onImport: () async {},
          onEdit: (_) {},
          onDelete: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('provider-cli-install-gate')), findsOneWidget);
  });

  testWidgets('android add page shows the gate instead of the form', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(const LlmProviderAddPage(cli: AgentId('claude'))),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('provider-cli-install-gate')), findsOneWidget);
    expect(find.byType(AppProviderFormPage), findsNothing);
  });
}
