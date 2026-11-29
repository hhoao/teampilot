import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/remote_cli_installer.dart';
import 'package:teampilot/services/cli/remote_cli_locator.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';

/// Mutable fake: the (fake) install can extend [byCommand] so the post-install
/// re-locate succeeds.
class _FakeRun {
  _FakeRun(this.byCommand);
  final Map<String, SshCommandResult> byCommand;
  final calls = <String>[];
  Future<SshCommandResult> call(String command) async {
    calls.add(command);
    return byCommand[command] ??
        const SshCommandResult(exitCode: 1, stdout: '');
  }
}

void main() {
  final installer = RemoteCliInstaller(
    locator: RemoteCliLocator(registry: AgentCatalog.instance),
  );

  test('locate returns path when CLI is present', () async {
    final run = _FakeRun({
      'command -v claude': const SshCommandResult(
        exitCode: 0,
        stdout: '/usr/bin/claude\n',
      ),
    });
    final path = await installer.locate(
      cli: const AgentId('claude'),
      run: run.call,
    );
    expect(path, '/usr/bin/claude');
  });

  test('locate returns null when CLI is absent', () async {
    final run = _FakeRun({});
    final path = await installer.locate(
      cli: const AgentId('claude'),
      run: run.call,
    );
    expect(path, isNull);
  });

  test(
    'already installed → returns located path, no install attempted',
    () async {
      final run = _FakeRun({
        'command -v claude': const SshCommandResult(
          exitCode: 0,
          stdout: '/usr/bin/claude\n',
        ),
      });
      var installed = false;
      final path = await installer.ensure(
        cli: const AgentId('claude'),
        run: run.call,
        optIn: true,
        supportsInstaller: true,
        install: ({required run, required onProgress}) async {
          installed = true;
          return '';
        },
      );
      expect(path, '/usr/bin/claude');
      expect(installed, isFalse);
    },
  );

  test('opt-in off + missing → error suggesting manual path', () async {
    final run = _FakeRun({});
    await expectLater(
      installer.ensure(
        cli: const AgentId('claude'),
        run: run.call,
        optIn: false,
        supportsInstaller: true,
      ),
      throwsA(
        isA<RemoteCliUnavailableException>().having(
          (e) => e.reason,
          'reason',
          RemoteCliUnavailableReason.optInOff,
        ),
      ),
    );
  });

  test('no installer capability → clear error', () async {
    final run = _FakeRun({});
    await expectLater(
      installer.ensure(
        cli: const AgentId('cursor'),
        run: run.call,
        optIn: true,
        supportsInstaller: false,
      ),
      throwsA(
        isA<RemoteCliUnavailableException>().having(
          (e) => e.reason,
          'reason',
          RemoteCliUnavailableReason.noInstaller,
        ),
      ),
    );
  });

  test(
    'opt-in on + supportsInstaller → runs install and uses reported path',
    () async {
      final fakeRun = _FakeRun({});
      final progress = <CliInstallProgress>[];
      final path = await installer.ensure(
        cli: const AgentId('codex'),
        run: fakeRun.call,
        optIn: true,
        supportsInstaller: true,
        onProgress: progress.add,
        install: ({required run, required onProgress}) async {
          onProgress(
            const CliInstallProgress(
              phase: CliInstallPhase.installingCli,
              detail: 'codex',
            ),
          );
          return '/usr/local/bin/codex';
        },
      );
      expect(path, '/usr/local/bin/codex');
      expect(
        progress.map((p) => p.phase),
        contains(CliInstallPhase.installingCli),
      );
      expect(progress.map((p) => p.detail), contains('codex'));
    },
  );

  test('install runs but reports no path → installFailed', () async {
    final run = _FakeRun({}); // stays missing even after install
    await expectLater(
      installer.ensure(
        cli: const AgentId('codex'),
        run: run.call,
        optIn: true,
        supportsInstaller: true,
        install: ({required run, required onProgress}) async {
          return '';
        },
      ),
      throwsA(
        isA<RemoteCliUnavailableException>().having(
          (e) => e.reason,
          'reason',
          RemoteCliUnavailableReason.installFailed,
        ),
      ),
    );
  });
}
