import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/cli_update_checker.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../support/cli_update_fakes.dart';
import '../../support/test_agent_catalog.dart';

void main() {
  const alpha = AgentId('alpha');
  const beta = AgentId('beta');
  const gamma = AgentId('gamma');

  TestAgentCatalog catalogWith({
    String alphaLatest = '2.0.0',
    String betaLatest = '1.0.0',
  }) {
    final catalog = TestAgentCatalog()
      ..registerCapabilities(
        alpha,
        fakeCliCapabilities(latest: alphaLatest, executableName: 'alpha'),
      )
      ..registerCapabilities(
        beta,
        fakeCliCapabilities(latest: betaLatest, executableName: 'beta'),
      )
      ..registerCapabilities(gamma, [
        const FakeCliExecutable(defaultExecutableName: 'gamma'),
      ]);
    return catalog;
  }

  test('returns only CLIs whose installed and latest tokens differ', () async {
    final checker = CliUpdateChecker(registry: catalogWith());
    final plane = LocalCliUpdatePlane(
      executablePathOf: (cli) => '/bin/${cli.value}',
      probe: (_) async => '1.0.0',
    );

    final result = await checker.check(plane);

    expect(result.checkedCount, 2);
    expect(result.entries, hasLength(1));
    expect(result.entries.single.cli, alpha);
    expect(result.entries.single.installed, '1.0.0');
    expect(result.entries.single.latest, '2.0.0');
    expect(result.entries.single.executablePath, '/bin/alpha');
  });

  test('excludes a CLI whose executable has no installer', () async {
    const noInstaller = AgentId('noinstaller');
    final catalog = TestAgentCatalog()
      ..registerCapabilities(noInstaller, [
        const FakeCliExecutable(
          defaultExecutableName: 'noinstaller',
          supportsInstaller: false,
        ),
        const FakeCliLatestVersion(FixedLatestVersionSource('9.9.9')),
      ]);
    final checker = CliUpdateChecker(registry: catalog);
    final plane = LocalCliUpdatePlane(
      executablePathOf: (_) => '/bin/noinstaller',
      probe: (_) async => '1.0.0',
    );

    final result = await checker.check(plane);

    expect(result.checkedCount, 0);
    expect(result.entries, isEmpty);
  });

  test(
    'skips missing paths, unknown versions, and CLIs without a source',
    () async {
      final checker = CliUpdateChecker(
        registry: catalogWith(alphaLatest: '1.0.0', betaLatest: '1.0.0'),
      );
      final plane = LocalCliUpdatePlane(
        executablePathOf: (cli) => cli == beta ? '' : '/bin/${cli.value}',
        probe: (path) async => path.endsWith('gamma') ? null : '1.0.0',
      );

      final result = await checker.check(plane);

      expect(result.entries, isEmpty);
      // alpha 完成比对；beta 无路径；gamma 无版本来源，不进入候选。
      expect(result.checkedCount, 1);
    },
  );

  test('v-prefixed installed versions do not count as updates', () async {
    final checker = CliUpdateChecker(
      registry: catalogWith(alphaLatest: '1.0.0', betaLatest: '1.0.0'),
    );
    final plane = LocalCliUpdatePlane(
      executablePathOf: (cli) => '/bin/${cli.value}',
      probe: (_) async => 'v1.0.0',
    );

    final result = await checker.check(plane);

    expect(result.entries, isEmpty);
    expect(result.checkedCount, 2);
  });

  test('remote plane compares against the remote installed version', () async {
    final checker = CliUpdateChecker(registry: catalogWith());
    final plane = RemoteCliUpdatePlane(
      id: 'ssh:p1',
      remoteInstalledVersionOf: (cli) async => cli == alpha ? '1.0.0' : null,
    );

    final result = await checker.check(plane);

    expect(result.checkedCount, 1);
    expect(result.entries.single.cli, alpha);
    expect(result.entries.single.executablePath, isNull);
  });

  test('one failing source does not abort the whole check', () async {
    final catalog = TestAgentCatalog()
      ..registerCapabilities(alpha, [
        const FakeCliExecutable(defaultExecutableName: 'alpha'),
        const FakeCliLatestVersion(_ThrowingSource()),
      ])
      ..registerCapabilities(
        beta,
        fakeCliCapabilities(latest: '2.0.0', executableName: 'beta'),
      );
    final checker = CliUpdateChecker(registry: catalog);
    final plane = LocalCliUpdatePlane(
      executablePathOf: (cli) => '/bin/${cli.value}',
      probe: (_) async => '1.0.0',
    );

    final result = await checker.check(plane);

    expect(result.entries.single.cli, beta);
    expect(result.checkedCount, 1);
  });

  test('local resolved callback fires for every compared CLI', () async {
    final resolved = <AgentId>[];
    final checker = CliUpdateChecker(registry: catalogWith());
    final plane = LocalCliUpdatePlane(
      executablePathOf: (cli) => '/bin/${cli.value}',
      probe: (_) async => '1.0.0',
      onResolved: (cli, _, _) => resolved.add(cli),
    );

    await checker.check(plane);

    expect(resolved.toSet(), {alpha, beta});
  });
}

final class _ThrowingSource implements LatestVersionSource {
  const _ThrowingSource();

  @override
  Future<String?> latestVersion(LatestVersionIo io) async =>
      throw StateError('boom');
}
