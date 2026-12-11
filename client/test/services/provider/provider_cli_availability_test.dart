import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/cubits/session_preferences_cubit.dart';
import 'package:teampilot/repositories/session_preferences_repository.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/provider/provider_cli_availability.dart';
import 'package:teampilot/services/remote/remote_cli_readiness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const cli = AgentId('claude');

  Future<SessionPreferencesCubit> makePrefs({
    Map<AgentId, String> located = const {},
    bool discoveryCompleted = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final store = await SharedPreferences.getInstance();
    final cubit = SessionPreferencesCubit(
      cliToolRegistry: AgentCatalog.instance,
      repository: SessionPreferencesRepository(store),
      locatedExecutables: located,
    );
    await cubit.load();
    if (discoveryCompleted) cubit.markLocalDiscoveryCompleted();
    return cubit;
  }

  ProviderCliAvailabilityResolver resolver({
    required StorageBackendMode mode,
    required SessionPreferencesCubit prefs,
    bool hasCapability = true,
    Future<RemoteCliReadiness> Function(RuntimeTarget, AgentId)? probe,
  }) {
    return ProviderCliAvailabilityResolver(
      mode: mode,
      target: mode == StorageBackendMode.native
          ? RuntimeTarget.local()
          : RuntimeTarget.ssh('host-a', label: 'host'),
      preferences: prefs,
      hasExecutableCapability: (_) => hasCapability,
      probeRemote: probe,
    );
  }

  test('native: discovery incomplete is unknown', () async {
    final prefs = await makePrefs();
    expect(
      await resolver(
        mode: StorageBackendMode.native,
        prefs: prefs,
      ).resolve(cli),
      ProviderCliAvailabilityState.unknown,
    );
  });

  test('native: known executable is installed', () async {
    final prefs = await makePrefs(
      located: {cli: '/usr/local/bin/claude'},
      discoveryCompleted: true,
    );
    expect(
      await resolver(
        mode: StorageBackendMode.native,
        prefs: prefs,
      ).resolve(cli),
      ProviderCliAvailabilityState.installed,
    );
  });

  test('native: no executable after discovery is missing', () async {
    final prefs = await makePrefs(discoveryCompleted: true);
    expect(
      await resolver(
        mode: StorageBackendMode.native,
        prefs: prefs,
      ).resolve(cli),
      ProviderCliAvailabilityState.missing,
    );
  });

  test('a CLI without CliExecutableCapability is never gated', () async {
    final prefs = await makePrefs(discoveryCompleted: true);
    expect(
      await resolver(
        mode: StorageBackendMode.native,
        prefs: prefs,
        hasCapability: false,
      ).resolve(cli),
      ProviderCliAvailabilityState.installed,
    );
  });

  test('wsl is unknown', () async {
    final prefs = await makePrefs(discoveryCompleted: true);
    expect(
      await resolver(mode: StorageBackendMode.wsl, prefs: prefs).resolve(cli),
      ProviderCliAvailabilityState.unknown,
    );
  });

  test('ssh: ready is installed', () async {
    final prefs = await makePrefs(discoveryCompleted: true);
    expect(
      await resolver(
        mode: StorageBackendMode.ssh,
        prefs: prefs,
        probe: (target, id) async => RemoteCliReady(
          targetId: target.id,
          cli: id,
          path: '/usr/bin/claude',
        ),
      ).resolve(cli),
      ProviderCliAvailabilityState.installed,
    );
  });

  test('ssh: missing is missing', () async {
    final prefs = await makePrefs(discoveryCompleted: true);
    expect(
      await resolver(
        mode: StorageBackendMode.ssh,
        prefs: prefs,
        probe: (target, id) async =>
            RemoteCliMissing(targetId: target.id, cli: id),
      ).resolve(cli),
      ProviderCliAvailabilityState.missing,
    );
  });

  test('ssh: failed probe is unknown', () async {
    final prefs = await makePrefs(discoveryCompleted: true);
    expect(
      await resolver(
        mode: StorageBackendMode.ssh,
        prefs: prefs,
        probe: (target, id) async =>
            RemoteCliFailed(targetId: target.id, cli: id, message: 'boom'),
      ).resolve(cli),
      ProviderCliAvailabilityState.unknown,
    );
  });

  test('ssh: thrown probe is unknown', () async {
    final prefs = await makePrefs(discoveryCompleted: true);
    expect(
      await resolver(
        mode: StorageBackendMode.ssh,
        prefs: prefs,
        probe: (target, id) async => throw StateError('offline'),
      ).resolve(cli),
      ProviderCliAvailabilityState.unknown,
    );
  });
}
