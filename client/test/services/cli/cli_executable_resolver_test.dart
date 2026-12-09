import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/cli/cli_executable_resolver.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// The decision layer: *which* binary runs for a CLI.
///
/// Startability is deliberately not asserted here — that belongs to
/// [CliSpawnPath] and is covered by its own tests.
void main() {
  const cli = AgentId('demo');
  const vendorExe = r'C:\Users\alice\.demo\bin\demo.exe';
  const discoveredCmd = r'C:\Users\alice\AppData\Roaming\npm\demo.cmd';

  CliExecutableResolver resolver({
    String userPath = '',
    String discoveredPath = '',
    Set<String> existing = const {},
    DemoCapability capability = const DemoCapability(),
  }) {
    return CliExecutableResolver(
      registry: _FakeCatalog(capability),
      userPathFor: (_) => userPath,
      discoveredPathFor: (_) => discoveredPath,
      spawnPath: CliSpawnPath(
        isWindows: true,
        environment: const {'PATH': r'C:\Users\alice\AppData\Roaming\npm'},
        fileExists: existing.contains,
      ),
    );
  }

  test('a configured path wins and keeps its provenance', () {
    final resolution = resolver(
      userPath: r'C:\tools\demo.cmd',
      discoveredPath: discoveredCmd,
      existing: {r'C:\tools\demo.cmd', discoveredCmd},
    ).resolve(cli);

    expect(resolution.executable, r'C:\tools\demo.cmd');
    expect(resolution.origin, CliExecutableOrigin.configured);
    expect(resolution.isPath, isTrue);
    expect(resolution.diagnostics, isEmpty);
  });

  test('discovery is used when nothing is configured', () {
    final resolution = resolver(
      discoveredPath: discoveredCmd,
      existing: {discoveredCmd},
    ).resolve(cli);

    expect(resolution.executable, discoveredCmd);
    expect(resolution.origin, CliExecutableOrigin.located);
  });

  test('a vendor install layout beats the bare command name', () {
    // qoder-cn: installed under ~/.qoder-cn, never on PATH.
    final resolution = resolver(
      existing: {vendorExe},
      capability: const DemoCapability(vendorPath: vendorExe),
    ).resolve(cli);

    expect(resolution.executable, vendorExe);
    expect(resolution.origin, CliExecutableOrigin.located);
    expect(resolution.isPath, isTrue);
  });

  test('falls back to the CLI command name when nothing is known', () {
    final resolution = resolver().resolve(cli);

    expect(resolution.executable, 'demo');
    expect(resolution.origin, CliExecutableOrigin.fallback);
    expect(resolution.isPath, isFalse);
    expect(resolution.diagnostics, contains('demo'));
  });

  test('a stale configured path is reported, not silently replaced', () {
    final resolution = resolver(
      userPath: r'C:\old\demo.cmd',
      discoveredPath: discoveredCmd,
      existing: {discoveredCmd},
    ).resolve(cli);

    // Switching to a different install behind the user's back would be worse
    // than telling them the pinned binary is gone.
    expect(resolution.executable, r'C:\old\demo.cmd');
    expect(resolution.origin, CliExecutableOrigin.configured);
    expect(resolution.diagnostics, contains('does not exist'));
  });

  test('normalizes an extensionless configured shim', () {
    final resolution = resolver(
      userPath: r'C:\npm\demo',
      existing: {r'C:\npm\demo.cmd'},
    ).resolve(cli);

    expect(resolution.executable, r'C:\npm\demo.cmd');
  });
}

final class _FakeCatalog implements AgentCapabilityCatalog {
  _FakeCatalog(this._capability);

  final DemoCapability _capability;

  @override
  T? capability<T extends AgentCapability>(AgentId id) {
    if (T == CliExecutableCapability) return _capability as T;
    if (T == CliPreferredLaunchExecutable) return _capability as T;
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class DemoCapability
    implements CliExecutableCapability, CliPreferredLaunchExecutable {
  const DemoCapability({this.vendorPath});

  final String? vendorPath;

  @override
  String get defaultExecutableName => 'demo';

  @override
  String get preferencesPathKey => 'demo';

  @override
  String get labelKey => 'demo.displayName';

  @override
  String? preferLaunchExecutable({
    required String userPath,
    required String? discoveredPath,
  }) {
    if (userPath.trim().isNotEmpty) return userPath.trim();
    final discovered = discoveredPath?.trim() ?? '';
    if (discovered.isNotEmpty) return discovered;
    return vendorPath;
  }

  @override
  CliExecutablePathRowSpec get executablePathRowSpec =>
      const CliExecutablePathRowSpec(
        titleKey: null,
        subtitleKey: null,
        fieldKey: 'demo-field',
        browseKey: 'demo-browse',
        resetKey: 'demo-reset',
        debouncerTag: 'demo',
        installKey: 'demo-install',
      );

  @override
  bool get supportsInstaller => false;

  @override
  Future<String?> locateRemote(SshCommandRunner run) async => null;

  @override
  Future<CliInstallResult> install(CliInstallContext context) async =>
      const CliInstallResult(success: false, message: 'unsupported');
}
