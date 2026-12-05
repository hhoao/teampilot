import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/install_job/install_cancel_policy.dart';
import 'package:teampilot/models/install_job/install_job_context.dart';
import 'package:teampilot/models/install_job/install_job_key.dart';
import 'package:teampilot/models/install_job/install_job_scope.dart';
import 'package:teampilot/models/install_job/install_job_spec.dart';
import 'package:teampilot/services/cli/cli_installer_service.dart';
import 'package:teampilot/services/install/install_job_keys.dart';
import 'package:teampilot/services/install/runners/cli_install_job_runner.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

class _FakeCliInstallerService extends CliInstallerService {
  _FakeCliInstallerService(this._handler)
    : super(cliToolRegistry: AgentCatalog.instance, isWindowsOverride: false);

  final Future<CliInstallResult> Function({
    required AgentId cli,
    required CliInstallMode mode,
    SshProfile? sshProfile,
    CliInstallProgressCallback? onProgress,
    bool Function()? isCancelled,
    void Function(Process process)? onProcessStarted,
    CliInstallOutputLine? onOutputLine,
  })
  _handler;

  @override
  Future<CliInstallResult> install({
    required AgentId cli,
    required CliInstallMode mode,
    SshProfile? sshProfile,
    CliInstallProgressCallback? onProgress,
    bool Function()? isCancelled,
    void Function(Process process)? onProcessStarted,
    CliInstallOutputLine? onOutputLine,
  }) {
    return _handler(
      cli: cli,
      mode: mode,
      sshProfile: sshProfile,
      onProgress: onProgress,
      isCancelled: isCancelled,
      onProcessStarted: onProcessStarted,
      onOutputLine: onOutputLine,
    );
  }
}

InstallJobSpec<CliInstallResult> _spec(InstallJobKey key) => InstallJobSpec(
  key: key,
  title: 'Install CLI',
  cancelPolicy: InstallCancelPolicy.cooperative,
  run: (ctx) => throw UnimplementedError(),
);

class _AdapterRecordingService extends CliInstallerService {
  _AdapterRecordingService()
    : super(cliToolRegistry: AgentCatalog.instance, isWindowsOverride: false);

  AcpAdapterInstaller? installer;
  CliInstallMode? mode;
  var cliInstallCalls = 0;

  @override
  Future<CliInstallResult> install({
    required AgentId cli,
    required CliInstallMode mode,
    SshProfile? sshProfile,
    CliInstallProgressCallback? onProgress,
    bool Function()? isCancelled,
    void Function(Process process)? onProcessStarted,
    CliInstallOutputLine? onOutputLine,
  }) async {
    cliInstallCalls++;
    return const CliInstallResult(success: true, message: 'cli');
  }

  @override
  Future<CliInstallResult> installAdapter({
    required AcpAdapterInstaller installer,
    required CliInstallMode mode,
    SshProfile? sshProfile,
    CliInstallProgressCallback? onProgress,
    bool Function()? isCancelled,
    void Function(Process process)? onProcessStarted,
    CliInstallOutputLine? onOutputLine,
  }) async {
    this.installer = installer;
    this.mode = mode;
    return CliInstallResult(
      success: true,
      message: 'adapter',
      executablePath: '/bin/${installer.executableName}',
    );
  }
}

void main() {
  group('CliInstallJobRunner adapter', () {
    test('supports and runs the Claude ACP adapter key locally', () async {
      final service = _AdapterRecordingService();
      final runner = CliInstallJobRunner(
        registry: AgentCatalog.instance,
        installerFactory: () => service,
        adapterResolver: (target) => target == 'adapter:claude-agent-acp'
            ? const ClaudeAcpAdapterInstaller()
            : null,
      );
      final key = InstallJobKeys.acpAdapter('adapter:claude-agent-acp');

      expect(runner.supports(key), isTrue);
      final result = await runner.run(_spec(key), InstallJobContext());

      expect(result.executablePath, '/bin/claude-agent-acp');
      expect(service.installer, isA<ClaudeAcpAdapterInstaller>());
      expect(service.mode, CliInstallMode.local);
      expect(service.cliInstallCalls, 0);
    });

    test('supports and runs the Codex ACP adapter key locally', () async {
      final service = _AdapterRecordingService();
      final runner = CliInstallJobRunner(
        registry: AgentCatalog.instance,
        installerFactory: () => service,
        adapterResolver: (target) => target == 'adapter:codex-acp'
            ? const CodexAcpAdapterInstaller()
            : null,
      );
      final key = InstallJobKeys.acpAdapter('adapter:codex-acp');

      expect(runner.supports(key), isTrue);
      final result = await runner.run(_spec(key), InstallJobContext());

      expect(result.executablePath, '/bin/codex-acp');
      expect(service.installer, isA<CodexAcpAdapterInstaller>());
      expect(service.cliInstallCalls, 0);
    });
  });

  group('CliInstallJobRunner', () {
    test('supports cliExecutable keys with known AgentId targets', () {
      final runner = CliInstallJobRunner(
        registry: AgentCatalog.instance,
        adapterResolver: (_) => null,
        installerFactory: () => _FakeCliInstallerService(({
          required cli,
          required mode,
          sshProfile,
          onProgress,
          isCancelled,
          onProcessStarted,
          onOutputLine,
        }) async {
          return const CliInstallResult(success: true, message: 'ok');
        }),
      );

      expect(
        runner.supports(
          InstallJobKeys.cli('claude', scope: const InstallJobScopeLocal()),
        ),
        isTrue,
      );
      expect(
        runner.supports(
          InstallJobKeys.toolchain('git', scope: const InstallJobScopeLocal()),
        ),
        isFalse,
      );
      expect(
        runner.supports(
          InstallJobKey(
            kind: InstallJobKind.cliExecutable,
            target: 'unknown-cli',
          ),
        ),
        isFalse,
      );
    });

    test('run installs locally and returns CliInstallResult', () async {
      AgentId? capturedCli;
      CliInstallMode? capturedMode;
      final runner = CliInstallJobRunner(
        registry: AgentCatalog.instance,
        adapterResolver: (_) => null,
        installerFactory: () => _FakeCliInstallerService(({
          required cli,
          required mode,
          sshProfile,
          onProgress,
          isCancelled,
          onProcessStarted,
          onOutputLine,
        }) async {
          capturedCli = cli;
          capturedMode = mode;
          return const CliInstallResult(
            success: true,
            message: 'Installed',
            executablePath: '/usr/local/bin/claude',
          );
        }),
      );

      final key = InstallJobKeys.cli(
        'claude',
        scope: const InstallJobScopeLocal(),
      );
      final result = await runner.run(_spec(key), InstallJobContext());

      expect(capturedCli, const AgentId('claude'));
      expect(capturedMode, CliInstallMode.local);
      expect(result.success, isTrue);
      expect(result.executablePath, '/usr/local/bin/claude');
    });

    test('run uses ssh mode when scope is ssh', () async {
      const profile = SshProfile(
        id: 'profile-1',
        name: 'Remote',
        host: 'example.com',
        username: 'dev',
      );
      CliInstallMode? capturedMode;
      SshProfile? capturedProfile;

      final runner = CliInstallJobRunner(
        registry: AgentCatalog.instance,
        adapterResolver: (_) => null,
        installerFactory: () => _FakeCliInstallerService(({
          required cli,
          required mode,
          sshProfile,
          onProgress,
          isCancelled,
          onProcessStarted,
          onOutputLine,
        }) async {
          capturedMode = mode;
          capturedProfile = sshProfile;
          return const CliInstallResult(success: true, message: 'ok');
        }),
        sshProfileById: (id) => id == 'profile-1' ? profile : null,
      );

      final key = InstallJobKeys.cli(
        'claude',
        scope: const InstallJobScopeSsh('profile-1'),
      );
      await runner.run(_spec(key), InstallJobContext());

      expect(capturedMode, CliInstallMode.ssh);
      expect(capturedProfile, profile);
    });

    test('run wires cancellation and process registration', () async {
      bool Function()? capturedCancelled;
      void Function(Process process)? capturedOnProcessStarted;

      final runner = CliInstallJobRunner(
        registry: AgentCatalog.instance,
        adapterResolver: (_) => null,
        installerFactory: () => _FakeCliInstallerService(({
          required cli,
          required mode,
          sshProfile,
          onProgress,
          isCancelled,
          onProcessStarted,
          onOutputLine,
        }) async {
          capturedCancelled = isCancelled;
          capturedOnProcessStarted = onProcessStarted;
          return const CliInstallResult(success: true, message: 'ok');
        }),
      );

      final ctx = InstallJobContext();
      final key = InstallJobKeys.cli(
        'claude',
        scope: const InstallJobScopeLocal(),
      );
      await runner.run(_spec(key), ctx);

      expect(capturedCancelled, isNotNull);
      expect(capturedCancelled!(), isFalse);
      ctx.requestCancel();
      expect(capturedCancelled!(), isTrue);

      final process = await Process.start('true', []);
      capturedOnProcessStarted!(process);
      await process.exitCode;
    });

    test('forwards ctx.appendLog as onOutputLine', () async {
      String? received;
      final service = _FakeCliInstallerService(({
        required cli,
        required mode,
        sshProfile,
        onProgress,
        isCancelled,
        onProcessStarted,
        onOutputLine,
      }) async {
        received = 'seen';
        onOutputLine?.call('hello');
        return const CliInstallResult(success: true, message: 'ok');
      });
      final runner = CliInstallJobRunner(
          registry: AgentCatalog.instance,
          installerFactory: () => service,
          adapterResolver: (_) => null,
        );
      final key = const InstallJobKey(
        kind: InstallJobKind.cliExecutable,
        target: 'claude',
      );
      final lines = <String>[];

      await runner.run(_spec(key), InstallJobContext(appendLog: lines.add));

      expect(received, 'seen');
      expect(lines, ['hello']);
    });

    test('run maps CliInstallProgress to reportPhase labels', () async {
      final reported = <String>[];
      final runner = CliInstallJobRunner(
        registry: AgentCatalog.instance,
        adapterResolver: (_) => null,
        installerFactory: () => _FakeCliInstallerService(({
          required cli,
          required mode,
          sshProfile,
          onProgress,
          isCancelled,
          onProcessStarted,
          onOutputLine,
        }) async {
          onProgress?.call(
            const CliInstallProgress(phase: CliInstallPhase.checkingNpm),
          );
          onProgress?.call(
            const CliInstallProgress(
              phase: CliInstallPhase.installingCli,
              detail: 'connecting',
            ),
          );
          onProgress?.call(
            const CliInstallProgress(
              phase: CliInstallPhase.installingCli,
              detail: 'added 42 packages',
            ),
          );
          return const CliInstallResult(success: true, message: 'ok');
        }),
      );

      final key = InstallJobKeys.cli(
        'claude',
        scope: const InstallJobScopeLocal(),
      );
      await runner.run(
        _spec(key),
        InstallJobContext(
          reportPhase: (label, {detail, fraction}) {
            reported.add(detail == null ? label : '$label|$detail');
          },
        ),
      );

      expect(reported, [
        'Checking npm',
        'Installing CLI',
        'Installing CLI|added 42 packages',
      ]);
    });

    test('run throws StateError when install fails', () async {
      final runner = CliInstallJobRunner(
        registry: AgentCatalog.instance,
        adapterResolver: (_) => null,
        installerFactory: () => _FakeCliInstallerService(({
          required cli,
          required mode,
          sshProfile,
          onProgress,
          isCancelled,
          onProcessStarted,
          onOutputLine,
        }) async {
          return const CliInstallResult(
            success: false,
            message: 'npm install failed',
          );
        }),
      );

      final key = InstallJobKeys.cli(
        'claude',
        scope: const InstallJobScopeLocal(),
      );
      expect(
        () => runner.run(_spec(key), InstallJobContext()),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'npm install failed',
          ),
        ),
      );
    });
  });
}
