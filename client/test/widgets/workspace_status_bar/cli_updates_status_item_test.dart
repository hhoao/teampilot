import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/cli_update_cubit.dart';
import 'package:teampilot/models/cli_update_entry.dart';
import 'package:teampilot/services/cli/cli_update_checker.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/widgets/workspace_status_bar/cli_updates_status_item.dart';
import 'package:teampilot/widgets/workspace_status_bar/workspace_status_bar.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../support/cli_update_fakes.dart';
import '../../support/test_agent_catalog.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

const _alpha = AgentId('alpha');

final _registry = TestAgentCatalog()
  ..registerCapabilities(
    _alpha,
    fakeCliCapabilities(latest: '2.0.0', executableName: 'alpha'),
  );

CliUpdateCubit _cubit({
  List<CliUpdateEntry> entries = const [],
  int checkedCount = 1,
}) {
  return CliUpdateCubit(
    check: (_) async =>
        CliUpdateCheckResult(entries: entries, checkedCount: checkedCount),
  );
}

const _entry = CliUpdateEntry(
  cli: _alpha,
  installed: '1.0.0',
  latest: '2.0.0',
  executablePath: '/bin/alpha',
);

Widget _host({required CliUpdateCubit cubit, required Widget child}) {
  final scheme = ColorScheme.fromSeed(seedColor: Colors.indigo);
  return BlocProvider<CliUpdateCubit>.value(
    value: cubit,
    child: AgentCatalogScope(
      registry: _registry,
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        locale: const Locale('en'),
        theme: ThemeData(colorScheme: scheme),
        home: TpTheme(
          data: TpThemeData.fromColorScheme(scheme, scale: 1),
          child: Scaffold(body: child),
        ),
      ),
    ),
  );
}

CliUpdatesStatusItem _item({
  Future<void> Function()? onRefresh,
  Future<void> Function(AgentId)? onUpdate,
  Future<void> Function()? onUpdateAll,
}) {
  return CliUpdatesStatusItem(
    onRefresh: onRefresh ?? () async {},
    onUpdate: onUpdate ?? (_) async {},
    onUpdateAll: onUpdateAll ?? () async {},
  );
}

void main() {
  testWidgets('pill shows the update count and the panel lists versions', (
    tester,
  ) async {
    final cubit = _cubit(entries: [_entry]);
    addTearDown(cubit.close);
    await cubit.check(
      const RemoteCliUpdatePlane(
        id: 'local',
        remoteInstalledVersionOf: _noVersion,
      ),
    );

    await tester.pumpWidget(
      _host(
        cubit: cubit,
        child: WorkspaceStatusBar(trailingItems: [_item()]),
      ),
    );
    await tester.pumpAndSettle();

    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l10n.cli.updatePillCount(count: 1)), findsOneWidget);

    await tester.tap(find.byKey(const Key('cli-updates-pill')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('cli-updates-panel')), findsOneWidget);
    expect(find.text(l10n.cli.updatePanelTitle(count: 1)), findsOneWidget);
    expect(find.text('1.0.0 → 2.0.0'), findsOneWidget);
    expect(find.text('alpha'), findsOneWidget);
  });

  testWidgets('zero updates keeps the pill and shows the empty state', (
    tester,
  ) async {
    final cubit = _cubit(entries: const []);
    addTearDown(cubit.close);
    await cubit.check(
      const RemoteCliUpdatePlane(
        id: 'local',
        remoteInstalledVersionOf: _noVersion,
      ),
    );

    await tester.pumpWidget(
      _host(
        cubit: cubit,
        child: WorkspaceStatusBar(trailingItems: [_item()]),
      ),
    );
    await tester.pumpAndSettle();

    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l10n.cli.updatePillNone), findsOneWidget);

    await tester.tap(find.byKey(const Key('cli-updates-pill')));
    await tester.pumpAndSettle();

    expect(find.text(l10n.cli.updatePanelEmpty), findsWidgets);
  });

  testWidgets('pill is hidden when no CLI is installed', (tester) async {
    final cubit = _cubit(checkedCount: 0);
    addTearDown(cubit.close);
    await cubit.check(
      const RemoteCliUpdatePlane(
        id: 'local',
        remoteInstalledVersionOf: _noVersion,
      ),
    );

    await tester.pumpWidget(
      _host(
        cubit: cubit,
        child: WorkspaceStatusBar(trailingItems: [_item()]),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('cli-updates-pill')), findsNothing);
  });

  testWidgets('row update, update all, and refresh fire their callbacks', (
    tester,
  ) async {
    final cubit = _cubit(entries: [_entry]);
    addTearDown(cubit.close);
    await cubit.check(
      const RemoteCliUpdatePlane(
        id: 'local',
        remoteInstalledVersionOf: _noVersion,
      ),
    );

    AgentId? updated;
    var updatedAll = 0;
    var refreshed = 0;

    await tester.pumpWidget(
      _host(
        cubit: cubit,
        child: WorkspaceStatusBar(
          trailingItems: [
            _item(
              onRefresh: () async => refreshed++,
              onUpdate: (cli) async => updated = cli,
              onUpdateAll: () async => updatedAll++,
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('cli-updates-pill')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('cli-update-alpha')));
    await tester.pumpAndSettle();
    expect(updated, _alpha);

    await tester.tap(find.byKey(const Key('cli-update-all')));
    await tester.pumpAndSettle();
    expect(updatedAll, 1);

    await tester.tap(find.byKey(const Key('cli-updates-refresh')));
    await tester.pumpAndSettle();
    // Opening the panel refreshes once; tapping refresh adds one more.
    expect(refreshed, 2);
  });
}

Future<String?> _noVersion(AgentId cli) async => null;
