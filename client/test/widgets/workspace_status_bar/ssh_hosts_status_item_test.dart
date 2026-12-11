import '../../support/ssh_connectivity_test_harness.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/ssh_connection_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/repositories/ssh_credential_store.dart';
import 'package:teampilot/repositories/ssh_known_host_repository.dart';
import 'package:teampilot/services/ssh/ssh_client_factory.dart';
import 'package:teampilot/services/ssh/ssh_connection_events.dart';
import 'package:teampilot/services/ssh/ssh_profile_connection_coordinator.dart';
import 'package:teampilot/services/ssh/ssh_profile_reconnect_policy.dart';
import 'package:teampilot/widgets/workspace_status_bar/ssh_hosts_status_item.dart';
import 'package:teampilot/widgets/workspace_status_bar/workspace_status_bar.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

class _ControllableSshConnectionCubit extends SshConnectionCubit {
  _ControllableSshConnectionCubit({
    required SshClientFactory factory,
    required SshProfileConnectionCoordinator coordinator,
  }) : super(
         factory: factory,
         coordinator: coordinator,
         connectivity: TestSshConnectivity(),
       );

  final connectCalls = <String>[];
  final disconnectCalls = <String>[];

  void seed(SshConnectionState next) => emit(next);

  @override
  Future<void> connect(String profileId, {bool switchHome = true}) async {
    connectCalls.add(profileId);
  }

  @override
  Future<void> disconnect(String profileId) async {
    disconnectCalls.add(profileId);
  }
}

class _Harness {
  _Harness() {
    events = SshConnectionEvents();
    factory = SshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      events: events,
    );
    coordinator = SshProfileConnectionCoordinator(
      factory: factory,
      events: events,
      profileResolver: (_) => null,
      policy: const SshProfileReconnectPolicy(maxAttempts: 0),
    );
  }

  late final SshConnectionEvents events;
  late final SshClientFactory factory;
  late final SshProfileConnectionCoordinator coordinator;

  _ControllableSshConnectionCubit createCubit() {
    return _ControllableSshConnectionCubit(
      factory: factory,
      coordinator: coordinator,
    );
  }

  Future<void> dispose() => coordinator.dispose();
}

Widget _host({required SshConnectionCubit cubit, required Widget child}) {
  return MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    locale: const Locale('en'),
    home: BlocProvider<SshConnectionCubit>.value(
      value: cubit,
      child: Scaffold(body: child),
    ),
  );
}

SshConnectionState _stateWithHosts({required List<SshHostConnectionVm> hosts}) {
  final order = hosts.map((h) => h.profileId).toList(growable: false);
  return SshConnectionState(
    hostsById: {for (final h in hosts) h.profileId: h},
    profileOrder: order,
  );
}

void main() {
  testWidgets('isEmpty → no ssh-hosts-pill', (tester) async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    final cubit = harness.createCubit();
    addTearDown(cubit.close);
    cubit.seed(const SshConnectionState());

    await tester.pumpWidget(
      _host(
        cubit: cubit,
        child: WorkspaceStatusBar(items: [SshHostsStatusItem()]),
      ),
    );

    expect(find.byKey(const Key('ssh-hosts-pill')), findsNothing);
  });

  testWidgets('with hosts → shows connected count label', (tester) async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    final cubit = harness.createCubit();
    addTearDown(cubit.close);
    cubit.seed(
      _stateWithHosts(
        hosts: const [
          SshHostConnectionVm(
            profileId: 'p1',
            label: 'dev',
            host: 'example.com',
            status: SshHostUiStatus.connected,
          ),
          SshHostConnectionVm(
            profileId: 'p2',
            label: 'staging',
            host: 'staging.example.com',
            status: SshHostUiStatus.disconnected,
          ),
        ],
      ),
    );

    await tester.pumpWidget(
      _host(
        cubit: cubit,
        child: WorkspaceStatusBar(items: [SshHostsStatusItem()]),
      ),
    );

    final l10n = await const AppLocalizationsCompatDelegate().load(
      const Locale('en'),
    );
    expect(find.byKey(const Key('ssh-hosts-pill')), findsOneWidget);
    expect(find.text(l10n.ssh.hostsPillCount(count: 1)), findsOneWidget);
  });

  testWidgets('tap Connect on inactive row → Cubit.connect called', (
    tester,
  ) async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    final cubit = harness.createCubit();
    addTearDown(cubit.close);
    cubit.seed(
      _stateWithHosts(
        hosts: const [
          SshHostConnectionVm(
            profileId: 'p-inactive',
            label: 'dev',
            host: 'example.com',
            status: SshHostUiStatus.disconnected,
          ),
        ],
      ),
    );

    await tester.pumpWidget(
      _host(
        cubit: cubit,
        child: WorkspaceStatusBar(items: [SshHostsStatusItem()]),
      ),
    );

    await tester.tap(find.byKey(const Key('ssh-hosts-pill')));
    await tester.pumpAndSettle();

    final l10n = await const AppLocalizationsCompatDelegate().load(
      const Locale('en'),
    );
    await tester.tap(find.text(l10n.sshProfile.connect));
    await tester.pump();

    expect(cubit.connectCalls, ['p-inactive']);
  });

  testWidgets('tap terminal on host row → onOpenTerminal invoked', (
    tester,
  ) async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    final cubit = harness.createCubit();
    addTearDown(cubit.close);
    cubit.seed(
      _stateWithHosts(
        hosts: const [
          SshHostConnectionVm(
            profileId: 'p-inactive',
            label: 'dev',
            host: 'example.com',
            status: SshHostUiStatus.disconnected,
          ),
        ],
      ),
    );

    final opened = <String>[];
    await tester.pumpWidget(
      _host(
        cubit: cubit,
        child: WorkspaceStatusBar(
          items: [SshHostsStatusItem(onOpenTerminal: opened.add)],
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('ssh-hosts-pill')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('ssh-host-terminal-p-inactive')));
    await tester.pump();

    expect(opened, ['p-inactive']);
  });

  testWidgets('tap Manage → onManage callback invoked', (tester) async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    final cubit = harness.createCubit();
    addTearDown(cubit.close);
    cubit.seed(
      _stateWithHosts(
        hosts: const [
          SshHostConnectionVm(
            profileId: 'p1',
            label: 'dev',
            host: 'example.com',
            status: SshHostUiStatus.disconnected,
          ),
        ],
      ),
    );

    var managed = 0;
    await tester.pumpWidget(
      _host(
        cubit: cubit,
        child: WorkspaceStatusBar(
          items: [SshHostsStatusItem(onManage: () => managed++)],
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('ssh-hosts-pill')));
    await tester.pumpAndSettle();

    final l10n = await const AppLocalizationsCompatDelegate().load(
      const Locale('en'),
    );
    await tester.tap(find.text(l10n.ssh.hostsManage));
    await tester.pump();

    expect(managed, 1);
  });

  testWidgets(
    'B-source workload host shown; home host hidden from count/rows',
    (tester) async {
      final harness = _Harness();
      addTearDown(harness.dispose);
      final cubit = harness.createCubit();
      addTearDown(cubit.close);
      cubit.seed(
        _stateWithHosts(
          hosts: const [
            SshHostConnectionVm(
              profileId: 'home',
              label: 'Home Server',
              host: 'home.example.com',
              status: SshHostUiStatus.connected,
            ),
            SshHostConnectionVm(
              profileId: 'workload',
              label: 'Workload A',
              host: 'work.example.com',
              status: SshHostUiStatus.connected,
            ),
          ],
        ),
      );

      await tester.pumpWidget(
        _host(
          cubit: cubit,
          child: WorkspaceStatusBar(
            items: [SshHostsStatusItem(homeSshProfileId: () => 'home')],
          ),
        ),
      );

      final l10n = await const AppLocalizationsCompatDelegate().load(
        const Locale('en'),
      );
      expect(find.byKey(const Key('ssh-hosts-pill')), findsOneWidget);
      // Only the B-source host is counted; the current home is filtered out.
      expect(find.text(l10n.ssh.hostsPillCount(count: 1)), findsOneWidget);

      await tester.tap(find.byKey(const Key('ssh-hosts-pill')));
      await tester.pumpAndSettle();

      expect(find.text('Workload A'), findsOneWidget);
      expect(find.text('Home Server'), findsNothing);
    },
  );

  testWidgets('home host hidden from inactive rows', (tester) async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    final cubit = harness.createCubit();
    addTearDown(cubit.close);
    cubit.seed(
      _stateWithHosts(
        hosts: const [
          SshHostConnectionVm(
            profileId: 'home',
            label: 'Home Server',
            host: 'home.example.com',
            status: SshHostUiStatus.disconnected,
          ),
          SshHostConnectionVm(
            profileId: 'workload',
            label: 'Workload A',
            host: 'work.example.com',
            status: SshHostUiStatus.disconnected,
          ),
        ],
      ),
    );

    await tester.pumpWidget(
      _host(
        cubit: cubit,
        child: WorkspaceStatusBar(
          items: [SshHostsStatusItem(homeSshProfileId: () => 'home')],
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('ssh-hosts-pill')));
    await tester.pumpAndSettle();

    expect(find.text('Workload A'), findsOneWidget);
    expect(find.text('Home Server'), findsNothing);
  });

  testWidgets('only the home host hides the pill (filtered isEmpty)', (
    tester,
  ) async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    final cubit = harness.createCubit();
    addTearDown(cubit.close);
    cubit.seed(
      _stateWithHosts(
        hosts: const [
          SshHostConnectionVm(
            profileId: 'home',
            label: 'Home Server',
            host: 'home.example.com',
            status: SshHostUiStatus.connected,
          ),
        ],
      ),
    );

    await tester.pumpWidget(
      _host(
        cubit: cubit,
        child: WorkspaceStatusBar(
          items: [SshHostsStatusItem(homeSshProfileId: () => 'home')],
        ),
      ),
    );

    expect(find.byKey(const Key('ssh-hosts-pill')), findsNothing);
  });
}
