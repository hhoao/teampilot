import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/provider/provider_login_executable.dart';
import 'package:teampilot/services/remote/remote_cli_readiness.dart';
import 'package:teampilot/services/storage/runtime_context.dart';

void main() {
  const target = RuntimeTarget(id: 'ssh:host-a', label: 'host');
  const cli = AgentId('claude');

  test('native uses the local resolver', () async {
    expect(
      await resolveProviderLoginExecutable(
        mode: StorageBackendMode.native,
        fallback: 'claude',
        resolveLocal: () => '/usr/bin/claude',
        probeRemote: null,
      ),
      '/usr/bin/claude',
    );
  });

  test('native missing returns null', () async {
    expect(
      await resolveProviderLoginExecutable(
        mode: StorageBackendMode.native,
        fallback: 'claude',
        resolveLocal: () => null,
        probeRemote: null,
      ),
      isNull,
    );
  });

  test('ssh missing returns null', () async {
    expect(
      await resolveProviderLoginExecutable(
        mode: StorageBackendMode.ssh,
        fallback: 'claude',
        resolveLocal: () => '/local/claude',
        probeRemote: () async =>
            const RemoteCliMissing(targetId: 'ssh:host-a', cli: cli),
      ),
      isNull,
    );
  });

  test('ssh ready returns the remote path', () async {
    expect(
      await resolveProviderLoginExecutable(
        mode: StorageBackendMode.ssh,
        fallback: 'claude',
        resolveLocal: () => null,
        probeRemote: () async => const RemoteCliReady(
          targetId: 'ssh:host-a',
          cli: cli,
          path: '/home/me/.local/bin/claude',
        ),
      ),
      '/home/me/.local/bin/claude',
    );
  });

  test('ssh failed keeps the fallback', () async {
    expect(
      await resolveProviderLoginExecutable(
        mode: StorageBackendMode.ssh,
        fallback: 'claude',
        resolveLocal: () => null,
        probeRemote: () async => const RemoteCliFailed(
          targetId: 'ssh:host-a',
          cli: cli,
          message: 'offline',
        ),
      ),
      'claude',
    );
  });

  test('ssh probe error keeps the fallback', () async {
    expect(
      await resolveProviderLoginExecutable(
        mode: StorageBackendMode.ssh,
        fallback: 'claude',
        resolveLocal: () => null,
        probeRemote: () async => throw StateError('offline'),
      ),
      'claude',
    );
  });

  test('wsl keeps the fallback without touching the local resolver', () async {
    var called = false;
    expect(
      await resolveProviderLoginExecutable(
        mode: StorageBackendMode.wsl,
        fallback: 'claude',
        resolveLocal: () {
          called = true;
          return null;
        },
        probeRemote: null,
      ),
      'claude',
    );
    expect(called, isFalse);
  });

  test('target is unused by the helper but kept for future probes', () {
    expect(target.kind, RuntimeKind.ssh);
  });
}
