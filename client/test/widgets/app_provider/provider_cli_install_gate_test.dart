import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalCupertinoLocalizations, GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/cubits/session_preferences_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/l10n/l10n_compat.dart';
import 'package:teampilot/repositories/session_preferences_repository.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/provider/provider_cli_availability.dart';
import 'package:teampilot/services/remote/remote_cli_readiness.dart';
import 'package:teampilot/services/storage/runtime_context.dart';
import 'package:teampilot/widgets/app_provider/provider_cli_install_gate.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';

void main() {
  setUpAll(AgentCatalog.instance.configureForTestWithNoopPorts);

  const cli = AgentId('claude');

  Future<SessionPreferencesCubit> makePrefs({
    bool installed = false,
    bool discoveryCompleted = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final store = await SharedPreferences.getInstance();
    final cubit = SessionPreferencesCubit(
      cliToolRegistry: AgentCatalog.instance,
      repository: SessionPreferencesRepository(store),
      locatedExecutables: installed
          ? {cli: '/usr/bin/claude'}
          : const {},
    );
    await cubit.load();
    if (discoveryCompleted) cubit.markLocalDiscoveryCompleted();
    return cubit;
  }

  Future<void> pumpGate(
    WidgetTester tester, {
    required ProviderCliAvailabilityState state,
    bool gateWhen = true,
    Widget child = const Text('child'),
    Future<void> Function(BuildContext)? openSettings,
  }) async {
    final prefs = await makePrefs(
      installed: state == ProviderCliAvailabilityState.installed,
      discoveryCompleted: state != ProviderCliAvailabilityState.unknown,
    );
    final resolver = ProviderCliAvailabilityResolver(
      mode: StorageBackendMode.native,
      target: RuntimeTarget.local(),
      preferences: prefs,
      hasExecutableCapability: (_) => true,
      probeRemote: (_, _) async => RemoteCliMissing(
        targetId: RuntimeTarget.localId,
        cli: cli,
      ),
    );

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
          child: ProviderCliInstallGate(
            cli: cli,
            gateWhen: gateWhen,
            resolver: resolver,
            openSettings: openSettings,
            child: child,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('missing renders the install gate instead of the child', (
    tester,
  ) async {
    await pumpGate(tester, state: ProviderCliAvailabilityState.missing);
    expect(find.byKey(const Key('provider-cli-install-gate')), findsOneWidget);
    expect(find.text('child'), findsNothing);
  });

  testWidgets('installed renders the child', (tester) async {
    await pumpGate(tester, state: ProviderCliAvailabilityState.installed);
    expect(find.byKey(const Key('provider-cli-install-gate')), findsNothing);
    expect(find.text('child'), findsOneWidget);
  });

  testWidgets('unknown renders the child', (tester) async {
    await pumpGate(tester, state: ProviderCliAvailabilityState.unknown);
    expect(find.byKey(const Key('provider-cli-install-gate')), findsNothing);
    expect(find.text('child'), findsOneWidget);
  });

  testWidgets('gateWhen false bypasses the gate', (tester) async {
    await pumpGate(
      tester,
      state: ProviderCliAvailabilityState.missing,
      gateWhen: false,
    );
    expect(find.byKey(const Key('provider-cli-install-gate')), findsNothing);
    expect(find.text('child'), findsOneWidget);
  });

  testWidgets('install button opens settings', (tester) async {
    var opened = 0;
    await pumpGate(
      tester,
      state: ProviderCliAvailabilityState.missing,
      openSettings: (_) async => opened++,
    );
    await tester.tap(find.byKey(const Key('provider-cli-install-action')));
    await tester.pumpAndSettle();
    expect(opened, 1);
  });
}
