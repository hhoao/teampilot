import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teampilot/cubits/session_preferences_cubit.dart';
import 'package:teampilot/models/cli_binary_kind.dart';
import 'package:teampilot/repositories/session_preferences_repository.dart';
import 'package:teampilot/services/cli/cli_local_discovery_bootstrap.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<SessionPreferencesCubit> makeCubit({
    Map<AgentId, String> locatedExecutables = const {},
    Map<String, String> locatedToolchains = const {},
  }) async {
    final prefs = await SharedPreferences.getInstance();
    return SessionPreferencesCubit(
      cliToolRegistry: AgentCatalog.instance,
      repository: SessionPreferencesRepository(prefs),
      locatedExecutables: locatedExecutables,
      locatedToolchains: locatedToolchains,
    );
  }

  test(
    'runLocalCliDiscovery merges CLI, adapter, toolchain, then versions',
    () async {
      final cubit = await makeCubit();
      await cubit.load();
      await runLocalCliDiscovery(
        cubit: cubit,
        locateCli: () async => {const AgentId('claude'): '/bin/claude'},
        locateAdapters: () async => {
          const AgentId('claude'): '/bin/claude-agent-acp',
        },
        locateToolchains: () async => {'git': '/usr/bin/git'},
        probeInstalled: (path) async => switch (path) {
          '/bin/claude' => '2.1.4',
          '/bin/claude-agent-acp' => '0.12.1',
          _ => null,
        },
      );
      expect(
        cubit.discoveredExecutablePath(const AgentId('claude')),
        '/bin/claude',
      );
      expect(
        cubit.discoveredAcpAdapterPath(const AgentId('claude')),
        '/bin/claude-agent-acp',
      );
      expect(
        cubit.installedVersion(const AgentId('claude'), CliBinaryKind.cli),
        '2.1.4',
      );
      expect(
        cubit.installedVersion(const AgentId('claude'), CliBinaryKind.adapter),
        '0.12.1',
      );
    },
  );

  test(
    'prefers the installer-reported adapter version over --version',
    () async {
      final cubit = await makeCubit();
      await cubit.load();
      final probed = <String>[];
      await runLocalCliDiscovery(
        cubit: cubit,
        locateCli: () async => const {},
        locateAdapters: () async => {
          const AgentId('antigravity'): '/opt/agy_acp_server.par',
        },
        locateToolchains: () async => const {},
        probeInstalled: (path) async {
          probed.add(path);
          return 'Built on Sat Oct 24 02:49:03 2026 (1792781343)';
        },
        resolveAdapterVersion: (cli) async =>
            cli == const AgentId('antigravity') ? '1.5.2' : null,
      );

      expect(
        cubit.installedVersion(
          const AgentId('antigravity'),
          CliBinaryKind.adapter,
        ),
        '1.5.2',
      );
      expect(probed, isEmpty);
    },
  );

  test('falls back to --version when the installer reports nothing', () async {
    final cubit = await makeCubit();
    await cubit.load();
    await runLocalCliDiscovery(
      cubit: cubit,
      locateCli: () async => const {},
      locateAdapters: () async => {
        const AgentId('claude'): '/bin/claude-agent-acp',
      },
      locateToolchains: () async => const {},
      probeInstalled: (path) async => '0.12.1',
      resolveAdapterVersion: (cli) async => null,
    );

    expect(
      cubit.installedVersion(const AgentId('claude'), CliBinaryKind.adapter),
      '0.12.1',
    );
  });
}
