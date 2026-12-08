import 'package:teampilot_common/agent_id.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/widgets/app_provider/app_provider_detail_panel.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

import '../../support/in_memory_filesystem.dart';
import '../../support/post_frame_test_harness.dart';

void main() {
  const provider = AppProviderConfig(
    id: 'claude-official',
    cli: AgentId('claude'),
    name: 'Claude Official',
    category: AppProviderCategory.official,
    isOfficial: true,
  );

  testWidgets('detail panel is read-only for provider credentials', (
    tester,
  ) async {
    await tester.pumpWidget(_wrapPanel(provider));
    await tester.pumpAndSettle();

    // Credential actions belong to the edit form; the detail panel only
    // reports the current status.
    expect(find.text('Sign in with Claude'), findsNothing);
    expect(find.text('Import from ~/.claude'), findsNothing);
    expect(find.text('Import file…'), findsNothing);
    expect(find.text('Sign out'), findsNothing);
    expect(find.text('Claude Official login'), findsNothing);

    expect(find.text('Unauthenticated'), findsWidgets);
  });
}

Widget _wrapPanel(AppProviderConfig provider) {
  final storage = fakeHomeStorage();
  return RepositoryProvider<HomeStorage>.value(
    value: storage,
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
        child: BlocProvider(
          create: (_) => AppProviderCubit(
            cliToolRegistry: AgentCatalog.instance,
            storage: storage,
            repository: testAppProviderRepository(storage: storage),
          ),
          child: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 1400,
              child: AppProviderDetailPanel(
                provider: provider,
                onEdit: () {},
                onDelete: () {},
                onShowModels: () {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
