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
import 'package:teampilot/widgets/app_provider/provider_model_picker_field.dart';
import 'package:teampilot/widgets/app_provider/provider_models_editor.dart';
import 'package:teampilot/widgets/tp_password_input.dart';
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
          ),
          onCancel: () {},
          onSaved: (submit) => saved = submit.draft,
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
    expect(saved!.apiKeyField, 'ANTHROPIC_AUTH_TOKEN');
    // ... and the record is slim: no frozen derived env, apiFormat, or the
    // duplicate api_key_field. The launch materializer derives env from above.
    final env = (saved!.config['env'] as Map?) ?? const {};
    expect(saved!.config.containsKey('apiFormat'), isFalse);
    expect(saved!.config.containsKey('api_key_field'), isFalse);
    expect(env.containsKey('ANTHROPIC_BASE_URL'), isFalse);
    expect(env.containsKey('ANTHROPIC_MODEL'), isFalse);
    expect(env.containsKey('ANTHROPIC_DEFAULT_HAIKU_MODEL'), isFalse);
    // Custom endpoints still edit tiers through the model list.
    await tester.scrollUntilVisible(
      find.byType(ProviderModelsEditor),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byType(ProviderModelsEditor), findsOneWidget);
    expect(find.byType(ProviderModelPickerField), findsNothing);
  });

  testWidgets('official account provider form omits model setup', (
    tester,
  ) async {
    AppProviderConfig? saved;
    await tester.pumpWidget(
      _wrapForm(
        AppProviderFormPage(
          registry: AgentCatalog.instance,
          cli: const AgentId('codebuddy'),
          onCancel: () {},
          onSaved: (submit) => saved = submit.draft,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ProviderModelPickerField), findsNothing);
    expect(find.byType(ProviderModelsEditor), findsNothing);
    expect(find.text('No models configured'), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pump();

    expect(saved!.isOfficial, isTrue);
  });

  testWidgets('custom gateway form leaves model selection to launch', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapForm(
        AppProviderFormPage(
          registry: AgentCatalog.instance,
          cli: const AgentId('codebuddy'),
          onCancel: () {},
          onSaved: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('app-provider-preset-codebuddy')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('OpenAI-compatible').last);
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, -2400));
    await tester.pumpAndSettle();

    expect(find.byType(ProviderModelPickerField), findsNothing);
    expect(find.byType(ProviderModelsEditor), findsNothing);
    expect(find.text('No models configured'), findsNothing);
  });

  testWidgets('provider form labels sit above fields and omits setup extras', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapForm(
        AppProviderFormPage(
          registry: AgentCatalog.instance,
          cli: const AgentId('qoder-cn'),
          onCancel: () {},
          onSaved: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Internal id'), findsNothing);

    final name = tester.widget<TpInput>(
      find.byKey(const Key('app-provider-name')),
    );
    expect(name.decoration?.labelText, isNull);
    expect(find.text('Display name'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Display name')).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const Key('app-provider-name'))).dy,
      ),
    );

    final website = tester
        .widgetList<TpInput>(find.byType(TpInput))
        .singleWhere(
          (input) => input.controller?.text == 'https://qoder.com.cn',
        );
    expect(website.decoration?.labelText, isNull);
    expect(find.text('Website'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Website')).dy,
      lessThan(tester.getTopLeft(find.text('https://qoder.com.cn')).dy),
    );

    await tester.drag(find.byType(ListView), const Offset(0, -2400));
    await tester.pumpAndSettle();
    expect(find.text('Reasoning effort'), findsNothing);
    expect(find.text('Advanced options'), findsNothing);
  });

  testWidgets('official grok preset is not a custom gateway', (tester) async {
    AppProviderConfig? saved;
    await tester.pumpWidget(
      _wrapForm(
        AppProviderFormPage(
          registry: AgentCatalog.instance,
          cli: const AgentId('grok'),
          onCancel: () {},
          onSaved: (submit) => saved = submit.draft,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -2400));
    await tester.pumpAndSettle();

    expect(find.text('Base URL'), findsNothing);
    expect(find.text('Default model'), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pump();
    expect(saved!.isOfficial, isTrue);
    expect(saved!.baseUrl, isEmpty);
  });

  testWidgets('official opencode preset is not a custom gateway', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapForm(
        AppProviderFormPage(
          registry: AgentCatalog.instance,
          cli: const AgentId('opencode'),
          onCancel: () {},
          onSaved: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -2400));
    await tester.pumpAndSettle();

    expect(find.text('Base URL'), findsNothing);
    expect(find.text('Default model'), findsNothing);

    await tester.drag(find.byType(ListView), const Offset(0, 2400));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('app-provider-preset-opencode')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('OpenAI').last);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -2400));
    await tester.pumpAndSettle();

    expect(find.text('Base URL'), findsOneWidget);
    expect(find.byKey(const Key('app-provider-auth-method')), findsNothing);
  });

  testWidgets('grok form offers sign-in or an API key, not both', (
    tester,
  ) async {
    AppProviderConfig? saved;
    await tester.pumpWidget(
      _wrapForm(
        AppProviderFormPage(
          registry: AgentCatalog.instance,
          cli: const AgentId('grok'),
          onCancel: () {},
          onSaved: (submit) => saved = submit.draft,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final authMethod = find.byKey(const Key('app-provider-auth-method'));
    expect(authMethod, findsOneWidget);
    expect(
      tester.getSize(authMethod).width,
      lessThan(tester.getSize(find.byType(ListView)).width - 48),
    );
    expect(
      find.text(
        'Sign in, or enter an API key. Only the selected method is used.',
      ),
      findsNothing,
    );
    expect(find.widgetWithText(FilledButton, 'Sign in'), findsOneWidget);
    expect(find.byType(TpPasswordInput), findsNothing);

    await tester.tap(find.text('API Key'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(FilledButton, 'Sign in'), findsNothing);
    expect(find.text('Import existing login'), findsNothing);
    expect(find.byType(TpPasswordInput), findsOneWidget);

    await tester.enterText(
      find.descendant(
        of: find.byType(TpPasswordInput),
        matching: find.byType(EditableText),
      ),
      'xai-secret',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    expect(find.byType(TpPasswordInput), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pump();
    expect(saved!.apiKey, isEmpty);
    expect(saved!.credentialLink, isEmpty);
    expect(saved!.replaceApiKey, isTrue);
  });

  testWidgets('codex official row offers sign-in or an API key', (
    tester,
  ) async {
    AppProviderConfig? saved;
    await tester.pumpWidget(
      _wrapForm(
        AppProviderFormPage(
          registry: AgentCatalog.instance,
          cli: const AgentId('codex'),
          onCancel: () {},
          onSaved: (submit) => saved = submit.draft,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('app-provider-auth-method')), findsOneWidget);
    expect(
      find.text(
        'Sign in and API key are mutually exclusive; the selected method '
        'takes effect after saving.',
      ),
      findsOneWidget,
    );
    expect(find.byType(TpPasswordInput), findsNothing);

    await tester.tap(find.text('API Key'));
    await tester.pumpAndSettle();

    expect(find.byType(TpPasswordInput), findsOneWidget);

    await tester.enterText(
      find.descendant(
        of: find.byType(TpPasswordInput),
        matching: find.byType(EditableText),
      ),
      'sk-openai',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pump();

    // A saved key is a complete credential: no "unauthenticated" badge.
    expect(saved!.apiKey, 'sk-openai');
    expect(saved!.credentialStatus, 'ready');
  });

  testWidgets('editing a grok provider with a key starts on the API key', (
    tester,
  ) async {
    AppProviderConfig? saved;
    await tester.pumpWidget(
      _wrapForm(
        AppProviderFormPage(
          registry: AgentCatalog.instance,
          cli: const AgentId('grok'),
          existing: const AppProviderConfig(
            id: 'xai',
            cli: AgentId('grok'),
            name: 'xAI',
            apiKey: 'xai-secret',
            credentialLink: 'vault:grok-key',
            isOfficial: true,
          ),
          onCancel: () {},
          onSaved: (submit) => saved = submit.draft,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TpPasswordInput), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Sign in'), findsNothing);

    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pump();

    expect(saved!.apiKey, isEmpty);
    expect(saved!.credentialLink, isEmpty);
    expect(saved!.replaceApiKey, isTrue);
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
