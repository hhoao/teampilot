import 'package:teampilot_common/agent_id.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/widgets/app_provider/app_provider_form_sheet.dart';
import '../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

void main() {
  testWidgets(
    'a form-side credential action waits for Save to create the provider row',
    (tester) async {
      final storage = fakeHomeStorage();
      final repository = createAppProviderRepository(
        linkedCredentialLookup: null,
        basePath: '/tp',
        storage: storage,
      );
      final cubit = AppProviderCubit(
        cliToolRegistry: AgentCatalog.instance,
        repository: repository,
        storage: storage,
      );
      await cubit.load();

      AppProviderConfig? saved;

      await tester.pumpWidget(
        RepositoryProvider<HomeStorage>.value(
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
              child: BlocProvider.value(
                value: cubit,
                child: Scaffold(
                  body: SizedBox(
                    width: 1000,
                    height: 1400,
                    child: AppProviderFormPage(
                      registry: AgentCatalog.instance,
                      cli: const AgentId('codex'),
                      onCancel: () {},
                      onSaved: (submit) => saved = submit.draft,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The add form opens on the CLI's first preset (OpenAI Official), which
      // is the OAuth provider, so the credential action bar is shown already.
      await tester.tap(find.text('Import from ~/.codex'));
      // The action also shows a toast; advance past its 5s auto-close timer
      // so no timer is left pending when the test tears down.
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();

      // Credential IO is keyed by provider id, so importing must not add a
      // provider row behind the user's back; only Save creates one.
      expect(cubit.state.providersFor(const AgentId('codex')), isEmpty);

      // Editing the display name must not re-derive the id the action already
      // targeted: the row has to keep the credential path it was written to.
      await tester.enterText(find.byType(TpInput).first, 'My Work Account');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();

      expect(saved, isNotNull);
      expect(saved!.id, 'openai-official');
      expect(saved!.name, 'My Work Account');
      // The import found no source in this test home, so the draft must not
      // claim readiness on its own.
      expect(saved!.credentialStatus, 'missing');
      expect(saved!.credentialUpdatedAt, 0);
    },
  );
}
