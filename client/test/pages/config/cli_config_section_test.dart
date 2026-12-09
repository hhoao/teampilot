import 'package:teampilot_common/agent_id.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/progress_activity_cubit.dart';
import 'package:teampilot/cubits/session_preferences_cubit.dart';
import 'package:teampilot/cubits/ssh_profile_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/cli_binary_kind.dart';
import 'package:teampilot/models/session_preferences.dart';
import 'package:teampilot/pages/config/cli_config_section.dart';
import 'package:teampilot/pages/config/cli_readiness_card.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/repositories/session_preferences_repository.dart';
import 'package:teampilot/services/app/connection_mode_service.dart';
import 'package:teampilot/services/cli/cli_installer_service.dart';
import 'package:teampilot/services/install/install_job_registry.dart';
import 'package:teampilot/services/install/install_job_runner_registry.dart';
import 'package:teampilot/services/install/runners/cli_install_job_runner.dart';
import 'package:teampilot/services/notification/notification_recorder.dart';
import 'package:teampilot/services/remote/remote_cli_readiness.dart';
import 'package:teampilot/services/ssh/ssh_client_factory.dart';
import 'package:teampilot/utils/ui/app_keys.dart';
import 'package:teampilot/widgets/app_toast/app_toast.dart';

import '../../support/post_frame_test_harness.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

class _FakeRecorder implements NotificationRecorder {
  @override
  void record({
    required String message,
    required TpToastVariant variant,
    String title = '',
    String payload = '',
  }) {}
}

class _AdapterInstallerService extends CliInstallerService {
  _AdapterInstallerService(this.installs)
    : super(cliToolRegistry: AgentCatalog.instance, isWindowsOverride: false);

  final List<String> installs;

  @override
  Future<CliInstallResult> installAdapter({
    required AcpAdapterInstaller installer,
    required CliInstallMode mode,
    sshProfile,
    onProgress,
    isCancelled,
    onProcessStarted,
    onOutputLine,
  }) async {
    installs.add(installer.executableName);
    return const CliInstallResult(
      success: true,
      message: 'Adapter installed',
      executablePath: '/bin/claude-agent-acp',
    );
  }
}

class _DelayedCliInstallerService extends CliInstallerService {
  _DelayedCliInstallerService()
    : super(cliToolRegistry: AgentCatalog.instance, isWindowsOverride: false);

  @override
  Future<CliInstallResult> install({
    required AgentId cli,
    required CliInstallMode mode,
    sshProfile,
    onProgress,
    isCancelled,
    onProcessStarted,
    onOutputLine,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 80));
    return CliInstallResult(
      success: true,
      message: 'Installed',
      executablePath: '/installed/${cli.value}',
    );
  }
}

/// Avoids real `npm view` when settings cards become visible.
CliVersionProbe _silentProbe() => CliVersionProbe(
  runner:
      (
        executable,
        arguments, {
        environment,
        stdoutEncoding,
        stderrEncoding,
      }) async {
        throw StateError('tests must not spawn $executable $arguments');
      },
  httpText: (uri) async => null,
);

Future<SessionPreferencesCubit> _makeCubit({
  Map<AgentId, String> locatedExecutables = const {},
  Map<AgentId, String> locatedAcpAdapters = const {},
  Map<String, String> locatedToolchains = const {},
}) async {
  final prefs = await SharedPreferences.getInstance();
  final cubit = SessionPreferencesCubit(
    cliToolRegistry: AgentCatalog.instance,
    repository: SessionPreferencesRepository(prefs),
    locatedExecutables: locatedExecutables,
    locatedAcpAdapters: locatedAcpAdapters,
    locatedToolchains: locatedToolchains,
  );
  await cubit.load();
  return cubit;
}

Widget _wrap(SessionPreferencesCubit cubit, {List<String>? adapterInstalls}) {
  final progressCubit = ProgressActivityCubit(historyRecorder: _FakeRecorder());
  final registry = InstallJobRegistry(
    progressCubit: progressCubit,
    runnerRegistry: InstallJobRunnerRegistry(
      runners: [
        CliInstallJobRunner(
          registry: AgentCatalog.instance,
          adapterResolver: (_) => null,
          installerFactory: () => adapterInstalls != null
              ? _AdapterInstallerService(adapterInstalls)
              : _DelayedCliInstallerService(),
        ),
      ],
    ),
  );

  return MultiRepositoryProvider(
    providers: [
      RepositoryProvider<ConnectionModeService>(
        create: (_) => ConnectionModeService(
          defaultTargetResolver: RuntimeTarget.local,
          hasSshProfiles: () => false,
        ),
      ),
      RepositoryProvider<InstallJobRegistry>.value(value: registry),
    ],
    child: BlocProvider.value(
      value: cubit,
      child: MaterialApp(
        builder: (context, child) =>
            AgentCatalogScope(registry: AgentCatalog.instance, child: child!),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: Scaffold(
          body: CliConfigWorkspace(
            showHeading: false,
            versionProbe: _silentProbe(),
          ),
        ),
      ),
    ),
  );
}

Widget _wrapCard(
  SessionPreferencesCubit cubit, {
  AgentId cli = const AgentId('claude'),
  Future<String?> Function()? locateOverride,
  CliVersionProbe? versionProbe,
}) {
  final progressCubit = ProgressActivityCubit(historyRecorder: _FakeRecorder());
  final registry = InstallJobRegistry(
    progressCubit: progressCubit,
    runnerRegistry: InstallJobRunnerRegistry(
      runners: [
        CliInstallJobRunner(
          registry: AgentCatalog.instance,
          adapterResolver: (_) => null,
          installerFactory: () => _DelayedCliInstallerService(),
        ),
      ],
    ),
  );

  return MultiRepositoryProvider(
    providers: [
      RepositoryProvider<ConnectionModeService>(
        create: (_) => ConnectionModeService(
          defaultTargetResolver: RuntimeTarget.local,
          hasSshProfiles: () => false,
        ),
      ),
      RepositoryProvider<InstallJobRegistry>.value(value: registry),
    ],
    child: BlocProvider.value(
      value: cubit,
      child: MaterialApp(
        builder: (context, child) =>
            AgentCatalogScope(registry: AgentCatalog.instance, child: child!),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: Scaffold(
          body: CliReadinessCard(
            cli: cli,
            cubit: cubit,
            versionProbe: versionProbe ?? _silentProbe(),
            locateOverride: locateOverride,
          ),
        ),
      ),
    ),
  );
}

Widget _wrapCardRemote(
  SessionPreferencesCubit cubit, {
  AgentId cli = const AgentId('claude'),
  required SshProfileCubit sshProfileCubit,
  required RemoteCliReadinessService readiness,
  CliVersionProbe? versionProbe,
}) {
  final progressCubit = ProgressActivityCubit(historyRecorder: _FakeRecorder());
  final registry = InstallJobRegistry(
    progressCubit: progressCubit,
    runnerRegistry: InstallJobRunnerRegistry(
      runners: [
        CliInstallJobRunner(
          registry: AgentCatalog.instance,
          adapterResolver: (_) => null,
          installerFactory: () => _DelayedCliInstallerService(),
        ),
      ],
    ),
  );

  return MultiRepositoryProvider(
    providers: [
      RepositoryProvider<ConnectionModeService>(
        create: (_) => ConnectionModeService(
          defaultTargetResolver: () =>
              const RuntimeTarget(id: 'ssh:host-a', label: 'host'),
          hasSshProfiles: () => true,
        ),
      ),
      RepositoryProvider<InstallJobRegistry>.value(value: registry),
      RepositoryProvider<RemoteCliReadinessService>.value(value: readiness),
      RepositoryProvider<SshClientFactory>.value(
        value: _ThrowingSshClientFactory(),
      ),
    ],
    child: BlocProvider<SshProfileCubit>.value(
      value: sshProfileCubit,
      child: BlocProvider.value(
        value: cubit,
        child: MaterialApp(
          builder: (context, child) =>
              AgentCatalogScope(registry: AgentCatalog.instance, child: child!),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          home: Scaffold(
            body: CliReadinessCard(
              cli: cli,
              cubit: cubit,
              versionProbe: versionProbe ?? _silentProbe(),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUp(() {
    setUpTestAppStorage();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(tearDownTestAppStorage);

  test('readinessChip is Ready when binaries are known with no updates', () {
    expect(
      readinessChip(
        cliKnown: true,
        needsAdapter: true,
        adapterKnown: true,
        cliUpdate: false,
        adapterUpdate: false,
      ),
      CliReadinessChipKind.ready,
    );
  });

  test('readinessChip needs setup when adapter is missing', () {
    expect(
      readinessChip(
        cliKnown: true,
        needsAdapter: true,
        adapterKnown: false,
        cliUpdate: false,
        adapterUpdate: false,
      ),
      CliReadinessChipKind.needsSetup,
    );
  });

  test('isVersionUpdateAvailable is string inequality, not semver', () {
    expect(
      isVersionUpdateAvailable(installed: '0.42.0', latest: '0.44.1'),
      isTrue,
    );
    expect(
      isVersionUpdateAvailable(installed: '0.44.1', latest: '0.44.1'),
      isFalse,
    );
    expect(
      isVersionUpdateAvailable(installed: null, latest: '0.44.1'),
      isFalse,
    );
    expect(
      isVersionUpdateAvailable(
        installed: '2.1.4 (Claude Code)',
        latest: '2.1.4',
      ),
      isFalse,
    );
    expect(
      isVersionUpdateAvailable(
        installed: '2.1.4 (Claude Code)',
        latest: '2.2.0',
      ),
      isTrue,
    );
    expect(
      isVersionUpdateAvailable(installed: 'v0.44.1', latest: '0.44.1'),
      isFalse,
    );
    expect(
      isVersionUpdateAvailable(
        installed: 'agentclientprotocol/codex-acp 2.2.2',
        latest: '2.2.2',
      ),
      isFalse,
    );
  });

  testWidgets('Ready chip when CLI and adapter paths and versions are known', (
    tester,
  ) async {
    final cubit = await _makeCubit(
      locatedExecutables: {const AgentId('claude'): '/usr/local/bin/claude'},
      locatedAcpAdapters: {
        const AgentId('claude'): '/usr/local/bin/claude-agent-acp',
      },
    );
    addTearDown(cubit.close);
    cubit.mergeBinaryVersion(
      cli: const AgentId('claude'),
      kind: CliBinaryKind.cli,
      installed: '2.0.0',
      latest: '2.0.0',
    );
    cubit.mergeBinaryVersion(
      cli: const AgentId('claude'),
      kind: CliBinaryKind.adapter,
      installed: '1.0.0',
      latest: '1.0.0',
    );

    await tester.pumpWidget(_wrap(cubit));
    await tester.pump();

    expect(find.text('Ready'), findsAtLeastNWidgets(1));
    expect(find.byKey(AppKeys.claudeCliExecutablePathField), findsOneWidget);
    expect(find.text('2.0.0'), findsWidgets);
    expect(find.byKey(AppKeys.claudeCliInstallButton), findsNothing);
    expect(find.byKey(AppKeys.claudeCliUpgradeButton), findsNothing);
    expect(find.byKey(AppKeys.claudeAcpAdapterInstallButton), findsNothing);
    expect(find.byKey(AppKeys.claudeAcpAdapterUpgradeButton), findsNothing);
    expect(find.byKey(AppKeys.acpProxyMachineCard), findsNothing);
  });

  testWidgets(
    'Needs setup shows adapter Install and Locate and keeps the transport pill',
    (tester) async {
      final cubit = await _makeCubit(
        locatedExecutables: {const AgentId('claude'): '/usr/local/bin/claude'},
      );
      addTearDown(cubit.close);

      await tester.pumpWidget(_wrap(cubit));
      await tester.pump();

      expect(find.byKey(AppKeys.claudeAcpAdapterInstallButton), findsOneWidget);
      expect(find.byKey(AppKeys.claudeAcpAdapterLocateButton), findsOneWidget);
      expect(find.byKey(AppKeys.claudePersonalAcpSwitch), findsOneWidget);
      expect(find.text('Needs setup'), findsAtLeastNWidgets(1));
    },
  );

  testWidgets(
    'remote: probes the ACP adapter on the host instead of local discovery',
    (tester) async {
      final cubit = await _makeCubit(
        locatedExecutables: {const AgentId('claude'): '/usr/local/bin/claude'},
      );
      addTearDown(cubit.close);

      const profile = SshProfile(
        id: 'host-a',
        name: 'host',
        host: 'host',
        username: 'u',
      );
      final sshProfileCubit = _MockSshProfileCubit();
      when(() => sshProfileCubit.state).thenReturn(
        const SshProfileState(profiles: [profile], selectedProfileId: 'host-a'),
      );
      when(
        () => sshProfileCubit.stream,
      ).thenAnswer((_) => const Stream.empty());

      final readiness = _FakeRemoteReadiness();

      await tester.pumpWidget(
        _wrapCardRemote(
          cubit,
          sshProfileCubit: sshProfileCubit,
          readiness: readiness,
        ),
      );
      await tester.pumpAndSettle();

      expect(readiness.probedKinds, contains(CliBinaryKind.adapter));
      expect(find.text('/home/u/.local/bin/claude-agent-acp'), findsOneWidget);
    },
  );

  testWidgets('remote: non-npm CLI Upgrade uses the host version', (
    tester,
  ) async {
    final cubit = await _makeCubit();
    addTearDown(cubit.close);
    cubit.mergeBinaryVersion(
      cli: const AgentId('grok'),
      kind: CliBinaryKind.cli,
      latest: '1.0.107',
    );

    const profile = SshProfile(
      id: 'host-a',
      name: 'host',
      host: 'host',
      username: 'u',
    );
    final sshProfileCubit = _MockSshProfileCubit();
    when(() => sshProfileCubit.state).thenReturn(
      const SshProfileState(profiles: [profile], selectedProfileId: 'host-a'),
    );
    when(
      () => sshProfileCubit.stream,
    ).thenAnswer((_) => const Stream.empty());

    final readiness = _FakeRemoteReadiness();

    await tester.pumpWidget(
      _wrapCardRemote(
        cubit,
        cli: const AgentId('grok'),
        sshProfileCubit: sshProfileCubit,
        readiness: readiness,
      ),
    );
    await tester.pumpAndSettle();

    expect(readiness.probedVersions, contains(true));
    expect(
      find.byKey(AppKeys.cliUpgradeButtonFor(const AgentId('grok'))),
      findsOneWidget,
    );
  });

  testWidgets(
    'remote: editing the CLI path re-probes and updates the shown version',
    (tester) async {
      final cubit = await _makeCubit();
      addTearDown(cubit.close);
      cubit.mergeBinaryVersion(
        cli: const AgentId('grok'),
        kind: CliBinaryKind.cli,
        latest: '1.0.107',
      );

      const profile = SshProfile(
        id: 'host-a',
        name: 'host',
        host: 'host',
        username: 'u',
      );
      final sshProfileCubit = _MockSshProfileCubit();
      when(() => sshProfileCubit.state).thenReturn(
        const SshProfileState(profiles: [profile], selectedProfileId: 'host-a'),
      );
      when(
        () => sshProfileCubit.stream,
      ).thenAnswer((_) => const Stream.empty());

      final readiness = _PersistingRemoteReadiness();

      await tester.pumpWidget(
        _wrapCardRemote(
          cubit,
          cli: const AgentId('grok'),
          sshProfileCubit: sshProfileCubit,
          readiness: readiness,
        ),
      );
      await tester.pumpAndSettle();

      // Stale host binary (1.0.0) vs latest (1.0.107) offers an Upgrade.
      expect(find.text('1.0.0'), findsOneWidget);
      expect(
        find.byKey(AppKeys.cliUpgradeButtonFor(const AgentId('grok'))),
        findsOneWidget,
      );

      // Editing the path persists an override; the card must re-probe the new
      // binary (version 1.0.107) instead of keeping the stale 1.0.0.
      final field = find.byKey(
        AppKeys.cliExecutablePathFieldFor(const AgentId('grok')),
      );
      await tester.tap(field);
      await tester.pump();
      await tester.enterText(field, '/opt/fresh/grok');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      expect(readiness.overrides[const AgentId('grok').value], '/opt/fresh/grok');
      expect(find.text('1.0.0'), findsNothing);
      expect(find.text('1.0.107'), findsOneWidget);
      expect(
        find.byKey(AppKeys.cliUpgradeButtonFor(const AgentId('grok'))),
        findsNothing,
      );
    },
  );

  testWidgets(
    'remote: editing the ACP adapter path re-probes and updates the shown version',
    (tester) async {
      final cubit = await _makeCubit();
      addTearDown(cubit.close);
      cubit.mergeBinaryVersion(
        cli: const AgentId('claude'),
        kind: CliBinaryKind.adapter,
        latest: '10.0.0',
      );

      const profile = SshProfile(
        id: 'host-a',
        name: 'host',
        host: 'host',
        username: 'u',
      );
      final sshProfileCubit = _MockSshProfileCubit();
      when(() => sshProfileCubit.state).thenReturn(
        const SshProfileState(profiles: [profile], selectedProfileId: 'host-a'),
      );
      when(
        () => sshProfileCubit.stream,
      ).thenAnswer((_) => const Stream.empty());

      final readiness = _PersistingRemoteReadiness();

      await tester.pumpWidget(
        _wrapCardRemote(
          cubit,
          sshProfileCubit: sshProfileCubit,
          readiness: readiness,
        ),
      );
      await tester.pumpAndSettle();

      // Stale host adapter (9.9.9) vs latest (10.0.0) offers an Upgrade.
      expect(find.text('9.9.9'), findsOneWidget);
      expect(
        find.byKey(AppKeys.acpAdapterUpgradeButtonFor(const AgentId('claude'))),
        findsOneWidget,
      );

      // Editing the adapter path persists an override; the card must re-probe
      // the new binary (version 10.0.0) instead of keeping the stale 9.9.9.
      final field = find.byKey(
        AppKeys.acpAdapterPathFieldFor(const AgentId('claude')),
      );
      await tester.tap(field);
      await tester.pump();
      await tester.enterText(field, '/opt/fresh/claude-agent-acp');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      expect(
        readiness.adapterOverrides[const AgentId('claude').value],
        '/opt/fresh/claude-agent-acp',
      );
      expect(find.text('9.9.9'), findsNothing);
      expect(find.text('10.0.0'), findsOneWidget);
      expect(
        find.byKey(AppKeys.acpAdapterUpgradeButtonFor(const AgentId('claude'))),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Update available shows Codex CLI Upgrade when npm versions differ',
    (tester) async {
      final cubit = await _makeCubit(
        locatedExecutables: {const AgentId('codex'): '/usr/local/bin/codex'},
        locatedAcpAdapters: {
          const AgentId('codex'): '/usr/local/bin/codex-acp',
        },
      );
      addTearDown(cubit.close);
      cubit.mergeBinaryVersion(
        cli: const AgentId('codex'),
        kind: CliBinaryKind.cli,
        installed: '0.42.0',
        latest: '0.44.1',
      );

      await tester.pumpWidget(_wrap(cubit));
      await tester.pump();

      expect(find.byKey(AppKeys.codexCliUpgradeButton), findsOneWidget);
      expect(find.text('Update available'), findsAtLeastNWidgets(1));
    },
  );

  testWidgets('non-npm CLI shows Upgrade from its version source', (
    tester,
  ) async {
    final cubit = await _makeCubit(
      locatedExecutables: {const AgentId('grok'): '/usr/local/bin/grok'},
    );
    addTearDown(cubit.close);
    cubit.mergeBinaryVersion(
      cli: const AgentId('grok'),
      kind: CliBinaryKind.cli,
      installed: '1.0.106',
    );

    await tester.pumpWidget(
      _wrapCard(
        cubit,
        cli: const AgentId('grok'),
        versionProbe: CliVersionProbe(
          runner:
              (exe, args, {environment, stdoutEncoding, stderrEncoding}) async {
                throw StateError('installed version is pre-merged');
              },
          httpText: (uri) async => '1.0.107',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(AppKeys.cliUpgradeButtonFor(const AgentId('grok'))),
      findsOneWidget,
    );
  });

  testWidgets(
    'ACP version suffix is the version token not the package banner',
    (tester) async {
      final cubit = await _makeCubit(
        locatedExecutables: {const AgentId('codex'): '/usr/local/bin/codex'},
        locatedAcpAdapters: {
          const AgentId('codex'): '/usr/local/bin/codex-acp',
        },
      );
      addTearDown(cubit.close);
      cubit.mergeBinaryVersion(
        cli: const AgentId('codex'),
        kind: CliBinaryKind.adapter,
        installed: 'agentclientprotocol/codex-acp 2.2.2',
      );

      await tester.pumpWidget(_wrap(cubit));
      await tester.pump();

      expect(find.text('2.2.2'), findsOneWidget);
      expect(
        find.textContaining('agentclientprotocol/codex-acp'),
        findsNothing,
      );
    },
  );

  testWidgets('Upgrade is hidden when --version suffix matches npm latest', (
    tester,
  ) async {
    final cubit = await _makeCubit(
      locatedExecutables: {const AgentId('codex'): '/usr/local/bin/codex'},
      locatedAcpAdapters: {const AgentId('codex'): '/usr/local/bin/codex-acp'},
    );
    addTearDown(cubit.close);
    cubit.mergeBinaryVersion(
      cli: const AgentId('codex'),
      kind: CliBinaryKind.cli,
      installed: '0.44.1 (Codex)',
      latest: '0.44.1',
    );

    await tester.pumpWidget(_wrap(cubit));
    await tester.pump();

    expect(find.byKey(AppKeys.codexCliUpgradeButton), findsNothing);
  });

  testWidgets('Cursor and OpenCode have no ACP path field', (tester) async {
    final cubit = await _makeCubit(
      locatedExecutables: {
        const AgentId('cursor'): '/usr/local/bin/cursor-agent',
        const AgentId('opencode'): '/usr/local/bin/opencode',
      },
    );
    addTearDown(cubit.close);
    await tester.pumpWidget(_wrap(cubit));
    await tester.pump();
    expect(
      find.byKey(AppKeys.acpAdapterPathFieldFor(const AgentId('cursor'))),
      findsNothing,
    );
    expect(
      find.byKey(AppKeys.acpAdapterPathFieldFor(const AgentId('opencode'))),
      findsNothing,
    );
    expect(find.byKey(AppKeys.cursorPersonalAcpSwitch), findsOneWidget);
    expect(find.byKey(AppKeys.opencodePersonalAcpSwitch), findsOneWidget);
    expect(find.byKey(AppKeys.cursorCliUpgradeButton), findsNothing);
  });

  testWidgets('editing ACP field persists; blur of discovered path does not', (
    tester,
  ) async {
    final cubit = await _makeCubit(
      locatedExecutables: {const AgentId('claude'): '/usr/local/bin/claude'},
      locatedAcpAdapters: {
        const AgentId('claude'): '/usr/local/bin/claude-agent-acp',
      },
    );
    addTearDown(cubit.close);
    await tester.pumpWidget(_wrapCard(cubit));
    await tester.pump();
    expect(cubit.configuredAcpAdapterPath(const AgentId('claude')), '');

    final acpField = find.byKey(
      AppKeys.acpAdapterPathFieldFor(const AgentId('claude')),
    );
    await tester.tap(acpField);
    await tester.pump();
    await tester.enterText(acpField, '/opt/custom-acp');
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      cubit.configuredAcpAdapterPath(const AgentId('claude')),
      '/opt/custom-acp',
    );
  });

  testWidgets('ACP pill toggles the CLI transport default', (tester) async {
    final cubit = await _makeCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(_wrapCard(cubit));
    await tester.pump();
    expect(cubit.acpDefaultFor(const AgentId('claude')), isTrue);

    await tester.tap(find.byIcon(Icons.terminal_rounded));
    await tester.pumpAndSettle();
    expect(cubit.acpDefaultFor(const AgentId('claude')), isFalse);

    await tester.tap(find.byIcon(Icons.chat_bubble_outline_rounded));
    await tester.pumpAndSettle();
    expect(cubit.acpDefaultFor(const AgentId('claude')), isTrue);
  });

  testWidgets('stored false preference marks the terminal segment active', (
    tester,
  ) async {
    final cubit = await _makeCubit();
    addTearDown(cubit.close);
    await cubit.setAcpDefaultFor(const AgentId('claude'), false);

    await tester.pumpWidget(_wrapCard(cubit));
    await tester.pump();

    expect(cubit.acpDefaultFor(const AgentId('claude')), isFalse);
    final terminal = tester.widget<Icon>(find.byIcon(Icons.terminal_rounded));
    final chat = tester.widget<Icon>(
      find.byIcon(Icons.chat_bubble_outline_rounded),
    );
    expect(terminal.color, Colors.white, reason: 'terminal is the active chip');
    expect(chat.color, isNot(Colors.white));
  });

  testWidgets('tapping the active pill segment does not write again', (
    tester,
  ) async {
    final cubit = await _makeCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(_wrapCard(cubit));
    await tester.pump();
    expect(cubit.acpDefaultFor(const AgentId('claude')), isTrue);

    var emissions = 0;
    final sub = cubit.stream.listen((_) => emissions++);
    addTearDown(sub.cancel);

    await tester.tap(find.byIcon(Icons.chat_bubble_outline_rounded));
    await tester.pumpAndSettle();

    expect(emissions, 0, reason: 'an active segment is a no-op');
    expect(cubit.acpDefaultFor(const AgentId('claude')), isTrue);
  });

  testWidgets('ACP pill replaces the old preference row', (tester) async {
    final cubit = await _makeCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(_wrapCard(cubit));
    await tester.pump();

    expect(
      find.byKey(AppKeys.personalAcpSwitchFor(const AgentId('claude'))),
      findsOneWidget,
    );
    expect(find.byType(Switch), findsNothing);
  });

  testWidgets('Gemini has no ACP pill', (tester) async {
    final cubit = await _makeCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(_wrap(cubit));
    await tester.pump();

    expect(
      find.byKey(AppKeys.personalAcpSwitchFor(const AgentId('gemini'))),
      findsNothing,
    );
    expect(find.byKey(AppKeys.claudePersonalAcpSwitch), findsOneWidget);
  });

  testWidgets('Cursor found has no Upgrade key', (tester) async {
    final cubit = await _makeCubit(
      locatedExecutables: {
        const AgentId('cursor'): '/usr/local/bin/cursor-agent',
      },
    );
    addTearDown(cubit.close);
    cubit.mergeBinaryVersion(
      cli: const AgentId('cursor'),
      kind: CliBinaryKind.cli,
      installed: '1.0.0',
    );

    await tester.pumpWidget(
      _wrapCard(
        cubit,
        cli: const AgentId('cursor'),
        // Cursor has no CliLatestVersionCapability, so this probe is never
        // consulted and no latest version is resolved.
        versionProbe: CliVersionProbe(
          runner:
              (exe, args, {environment, stdoutEncoding, stderrEncoding}) async {
                throw StateError('installed version is pre-merged');
              },
          httpText: (uri) async => '9.9.9',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(AppKeys.cursorCliUpgradeButton), findsNothing);
    expect(find.byKey(AppKeys.cursorCliInstallButton), findsNothing);
  });

  testWidgets('ACP pill and adapter actions render for Claude', (tester) async {
    final cubit = await _makeCubit(
      locatedExecutables: {const AgentId('claude'): '/usr/local/bin/claude'},
    );
    addTearDown(cubit.close);

    await tester.pumpWidget(_wrap(cubit));
    await tester.pump();

    expect(
      find.byKey(AppKeys.personalAcpSwitchFor(const AgentId('claude'))),
      findsOneWidget,
    );
    expect(find.byKey(AppKeys.claudeAcpAdapterInstallButton), findsOneWidget);
    expect(find.byKey(AppKeys.claudeAcpAdapterLocateButton), findsOneWidget);
  });

  testWidgets('Codex adapter install uses the shared install label and key', (
    tester,
  ) async {
    final cubit = await _makeCubit(
      locatedExecutables: {const AgentId('codex'): '/usr/local/bin/codex'},
    );
    addTearDown(cubit.close);
    final l10n = lookupAppLocalizations(const Locale('en'));

    await tester.pumpWidget(_wrap(cubit));
    await tester.pump();

    final button = find.byKey(AppKeys.codexAcpAdapterInstallButton);
    expect(button, findsOneWidget);
    expect(
      find.descendant(of: button, matching: find.text(l10n.cli.installButton)),
      findsOneWidget,
    );
  });

  testWidgets('shows install button when CLI path is unknown', (tester) async {
    final cubit = await _makeCubit();
    addTearDown(cubit.close);

    await tester.pumpWidget(_wrap(cubit));
    await tester.pump();

    expect(find.byKey(AppKeys.cursorCliInstallButton), findsOneWidget);
    expect(find.byKey(AppKeys.claudeCliInstallButton), findsOneWidget);
    expect(find.byKey(AppKeys.codexCliInstallButton), findsOneWidget);
  });

  testWidgets('shows Locate when CLI path is empty', (tester) async {
    final cubit = await _makeCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(_wrap(cubit));
    await tester.pump();

    final button = find.byKey(AppKeys.cursorCliExecutablePathResetButton);
    expect(button, findsOneWidget);
    expect(
      find.descendant(of: button, matching: find.text('Locate')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: button, matching: find.text('Reset')),
      findsNothing,
    );
  });

  testWidgets('shows Reset when CLI path is configured', (tester) async {
    final cubit = await _makeCubit();
    addTearDown(cubit.close);
    await cubit.setCliExecutablePathFor(
      const AgentId('cursor'),
      '/custom/cursor-agent',
    );
    await tester.pumpWidget(_wrap(cubit));
    await tester.pump();

    final button = find.byKey(AppKeys.cursorCliExecutablePathResetButton);
    expect(
      find.descendant(of: button, matching: find.text('Reset')),
      findsOneWidget,
    );
    expect(
      find.byKey(AppKeys.cliExecutablePathFieldFor(const AgentId('cursor'))),
      findsOneWidget,
    );
    expect(find.text('/custom/cursor-agent'), findsOneWidget);
  });

  testWidgets('Locate success writes and persists path', (tester) async {
    final cubit = await _makeCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(
      _wrapCard(cubit, locateOverride: () async => '/found/claude'),
    );
    await tester.pump();
    await tester.tap(find.byKey(AppKeys.claudeCliExecutablePathResetButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      cubit.configuredExecutablePath(const AgentId('claude')),
      '/found/claude',
    );
    expect(find.byKey(AppKeys.claudeCliExecutablePathField), findsOneWidget);
    expect(find.text('/found/claude'), findsOneWidget);
    expect(find.text('Reset'), findsOneWidget);
    AppToast.dismiss();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  });

  testWidgets('install button uses registry and persists after unmount', (
    tester,
  ) async {
    final cubit = await _makeCubit();
    addTearDown(cubit.close);

    await tester.pumpWidget(_wrapCard(cubit));
    await tester.pump();
    await tester.tap(find.byKey(AppKeys.claudeCliInstallButton));
    await tester.pump();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(
      cubit.configuredExecutablePath(const AgentId('claude')),
      '/installed/claude',
    );
  });

  testWidgets('each launchable CLI is in its own outlined card', (
    tester,
  ) async {
    final cubit = await _makeCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(_wrap(cubit));
    await tester.pump();

    final registry = AgentCatalog.instance;
    final clis = registry.launchable
        .where(
          (def) => registry.capability<CliExecutableCapability>(def.id) != null,
        )
        .toList();
    expect(find.byType(CliReadinessCard), findsNWidgets(clis.length));

    final cardIdentities = <int>{};
    for (var i = 0; i < clis.length; i++) {
      final enclosing = find.ancestor(
        of: find.byType(CliReadinessCard).at(i),
        matching: find.byType(TpCard),
      );
      expect(enclosing, findsOneWidget);
      cardIdentities.add(identityHashCode(tester.widget<TpCard>(enclosing)));
    }
    expect(cardIdentities, hasLength(clis.length));
  });

  testWidgets('CLI path actions sit beside the field without a Flexible gap', (
    tester,
  ) async {
    final cubit = await _makeCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(_wrap(cubit));
    await tester.pump();

    expect(
      find.ancestor(
        of: find.byKey(AppKeys.claudeCliExecutablePathBrowseButton),
        matching: find.byType(Flexible),
      ),
      findsNothing,
    );
  });

  testWidgets('hides toolchain install buttons when paths are known', (
    tester,
  ) async {
    final cubit = await _makeCubit(
      locatedToolchains: const {
        SessionPreferences.toolchainGit: '/usr/bin/git',
        SessionPreferences.toolchainNode: '/usr/bin/node',
      },
    );
    addTearDown(cubit.close);

    await tester.pumpWidget(_wrap(cubit));
    await tester.pump();

    expect(find.byKey(AppKeys.gitToolchainInstallButton), findsNothing);
    expect(find.byKey(AppKeys.nodeToolchainInstallButton), findsNothing);
  });
}

class _MockSshProfileCubit extends Mock implements SshProfileCubit {}

/// Records the `kind` each remote probe was asked for; always reports ready.
class _FakeRemoteReadiness extends RemoteCliReadinessService {
  _FakeRemoteReadiness()
    : super(
        registry: AgentCatalog.instance,
        sshClientFactory: _ThrowingSshClientFactory(),
        profileById: (_) => null,
        cliPathOverride: (_, __) async => null,
        setCliPathOverride: (_, __, ___) async {},
      );

  final probedKinds = <CliBinaryKind>[];
  final probedVersions = <bool>[];

  @override
  Future<RemoteCliReadiness> probe({
    required RuntimeTarget target,
    required AgentId cli,
    CliBinaryKind kind = CliBinaryKind.cli,
    bool includeVersion = false,
  }) async {
    probedKinds.add(kind);
    probedVersions.add(includeVersion);
    return RemoteCliReady(
      targetId: target.id,
      cli: cli,
      path: kind == CliBinaryKind.adapter
          ? '/home/u/.local/bin/claude-agent-acp'
          : '/home/u/.local/bin/${cli.value}',
      version: includeVersion ? '1.0.0' : null,
    );
  }
}

class _ThrowingSshClientFactory implements SshClientFactory {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// Persists CLI path overrides and derives the probed version from them, so a
/// path edit visibly changes the reported installed version.
class _PersistingRemoteReadiness extends RemoteCliReadinessService {
  _PersistingRemoteReadiness()
    : this._(<String, String>{}, <String, String>{});

  _PersistingRemoteReadiness._(
    Map<String, String> cliStore,
    Map<String, String> adapterStore,
  ) : _overrides = cliStore,
      _adapterOverrides = adapterStore,
      super(
        registry: AgentCatalog.instance,
        sshClientFactory: _ThrowingSshClientFactory(),
        profileById: (_) => null,
        cliPathOverride: (_, cli) async => cliStore[cli],
        setCliPathOverride: (_, cli, value) async {
          cliStore[cli] = value;
        },
        acpAdapterPathOverride: (_, cli) async => adapterStore[cli],
        setAcpAdapterPathOverride: (_, cli, value) async {
          adapterStore[cli] = value;
        },
      );

  final Map<String, String> _overrides;
  final Map<String, String> _adapterOverrides;

  Map<String, String> get overrides => _overrides;
  Map<String, String> get adapterOverrides => _adapterOverrides;

  @override
  Future<RemoteCliReadiness> probe({
    required RuntimeTarget target,
    required AgentId cli,
    CliBinaryKind kind = CliBinaryKind.cli,
    bool includeVersion = false,
  }) async {
    final override = (_overrides[cli.value] ?? '').trim();
    final adapterOverride = (_adapterOverrides[cli.value] ?? '').trim();
    final String version;
    if (!includeVersion) {
      version = '';
    } else if (kind == CliBinaryKind.adapter) {
      version = adapterOverride.isEmpty ? '9.9.9' : '10.0.0';
    } else {
      version = override.isEmpty ? '1.0.0' : '1.0.107';
    }
    return RemoteCliReady(
      targetId: target.id,
      cli: cli,
      path: kind == CliBinaryKind.adapter
          ? (adapterOverride.isNotEmpty
                ? adapterOverride
                : '/home/u/.local/bin/claude-agent-acp')
          : (override.isNotEmpty ? override : '/home/u/.local/bin/${cli.value}'),
      version: includeVersion ? version : null,
    );
  }
}

