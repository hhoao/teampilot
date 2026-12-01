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
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/widgets/app_provider/app_provider_form_sheet.dart';
import 'package:shared_ui/shared_ui.dart';
import '../../support/in_memory_filesystem.dart';
import '../../support/post_frame_test_harness.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

void main() {
  testWidgets('new provider defaults to the first preset, custom last', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapForm(
        AppProviderFormPage(
          registry: AgentCatalog.instance,
          cli: const AgentId('codex'),
          onCancel: () {},
          onSaved: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    TpSelect<String> presetSelect() => tester.widget<TpSelect<String>>(
      find.byKey(const ValueKey('app-provider-preset-codex')),
    );

    expect(presetSelect().items.first, 'openai-official');
    expect(presetSelect().items.last, 'custom');
    expect(presetSelect().initialItem, 'openai-official');

    String nameText() => tester
        .widget<TpInput>(find.byKey(const Key('app-provider-name')))
        .controller!
        .text;
    // The first preset's template is applied to the form.
    expect(nameText(), 'OpenAI Official');

    // Switching to Custom clears the prefilled preset draft.
    await tester.tap(find.byKey(const ValueKey('app-provider-preset-codex')));
    await tester.pumpAndSettle();
    // Custom is last; narrow the long overlay via its search field.
    await tester.enterText(
      find.descendant(
        of: find.byType(TpSelectSearchField),
        matching: find.byType(TextField),
      ),
      'Custom',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom').last);
    await tester.pumpAndSettle();

    expect(presetSelect().initialItem, 'custom');
    expect(nameText(), '');
  });

  testWidgets('claude provider form shows advanced options', (tester) async {
    await tester.pumpWidget(
      _wrapForm(
        AppProviderFormPage(
          registry: AgentCatalog.instance,
          cli: const AgentId('claude'),
          onCancel: () {},
          onSaved: (_) {},
        ),
      ),
    );

    await tester.scrollUntilVisible(
      find.text('Advanced options'),
      300,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.text('Advanced options'), findsOneWidget);
    expect(find.text('Authentication field'), findsOneWidget);
    // The dead 'API format' field was removed too.
    expect(find.text('API format'), findsNothing);
    // Legacy per-tier model-mapping fields were removed; tiers now come from
    // the model list (⭐ main / ⚡ background).
    expect(find.text('Haiku default model'), findsNothing);
    expect(find.text('Sonnet default model'), findsNothing);
    expect(find.text('Opus default model'), findsNothing);
  });

  testWidgets('switching cli resets preset dropdown without crashing', (
    tester,
  ) async {
    var cli = const AgentId('codex');

    await tester.pumpWidget(
      MaterialApp(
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
              storage: fakeHomeStorage(),
              repository: testAppProviderRepository(storage: fakeHomeStorage()),
            ),
            child: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: SizedBox(
                  width: 900,
                  height: 1000,
                  child: AppProviderFormPage(
                    registry: AgentCatalog.instance,
                    key: ValueKey(cli),
                    cli: cli,
                    onCliChanged: (next) => setState(() => cli = next),
                    onCancel: () {},
                    onSaved: (_) {},
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(TpSelect<AgentId>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Claude Code').last);
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Advanced options'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Advanced options'), findsOneWidget);
  });

  testWidgets('claude provider form drops legacy per-tier mapping fields', (
    tester,
  ) async {
    AppProviderConfig? saved;
    await tester.pumpWidget(
      _wrapForm(
        AppProviderFormPage(
          registry: AgentCatalog.instance,
          cli: const AgentId('claude'),
          existing: const AppProviderConfig(
            id: 'test-provider',
            cli: AgentId('claude'),
            name: 'Test Provider',
            baseUrl: 'https://api.test',
            defaultModel: 'main-model',
          ),
          onCancel: () {},
          onSaved: (provider) => saved = provider,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Advanced options'),
      300,
      scrollable: find.byType(Scrollable).first,
    );

    // The raw per-tier mapping fields are gone; tiers come from the model list.
    expect(find.text('Haiku default model'), findsNothing);
    expect(find.text('Sonnet default model'), findsNothing);
    expect(find.text('Opus default model'), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pump();

    // Endpoint/model stay on the canonical top-level fields ...
    expect(saved!.baseUrl, 'https://api.test');
    expect(saved!.defaultModel, 'main-model');
    expect(saved!.apiKeyField, 'ANTHROPIC_AUTH_TOKEN');
    // ... and the record is slim: no frozen derived env, apiFormat, or the
    // duplicate api_key_field. The launch materializer derives env from above.
    final env = (saved!.config['env'] as Map?) ?? const {};
    expect(saved!.config.containsKey('apiFormat'), isFalse);
    expect(saved!.config.containsKey('api_key_field'), isFalse);
    expect(env.containsKey('ANTHROPIC_BASE_URL'), isFalse);
    expect(env.containsKey('ANTHROPIC_MODEL'), isFalse);
    expect(env.containsKey('ANTHROPIC_DEFAULT_HAIKU_MODEL'), isFalse);
  });
}

Widget _wrapForm(Widget form) {
  return MaterialApp(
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
          storage: fakeHomeStorage(),
          repository: testAppProviderRepository(storage: fakeHomeStorage()),
        ),
        child: Scaffold(body: SizedBox(width: 1000, height: 1400, child: form)),
      ),
    ),
  );
}
