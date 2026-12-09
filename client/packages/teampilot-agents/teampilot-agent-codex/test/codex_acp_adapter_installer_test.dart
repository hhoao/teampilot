import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_codex/teampilot_agent_codex.dart';

void main() {
  test('installer reports the adapter npm package and executable', () {
    const installer = CodexAcpAdapterInstaller();
    expect(installer.npmPackage, '@agentclientprotocol/codex-acp');
    expect(installer.executableName, 'codex-acp');
    expect(installer.displayName, 'Codex ACP adapter');
    expect(installer.executableName, CodexAcpCapability.adapterName);
  });

  test('latest version comes from the registry when available', () async {
    final installer = CodexAcpAdapterInstaller(
      releases: _StubReleases('2.13.0'),
    );
    expect(
      await installer.latestVersionSource.latestVersion(const _NullIo()),
      '2.13.0',
    );
  });

  test('latest version falls back to npm without a registry source', () async {
    final io = _RecordingIo();
    expect(
      await const CodexAcpAdapterInstaller().latestVersionSource.latestVersion(
        io,
      ),
      isNull,
    );
    expect(io.npmPackages, ['@agentclientprotocol/codex-acp']);
  });

  test('latest version asks the registry for codex-acp', () async {
    final source = _StubReleases('2.13.0');
    await CodexAcpAdapterInstaller(
      releases: source,
    ).latestVersionSource.latestVersion(const _NullIo());
    expect(source.requested, ['codex-acp']);
  });

  test('latest version falls back to npm when the registry has no entry', () async {
    final io = _RecordingIo();
    final installer = CodexAcpAdapterInstaller(releases: _StubReleases(null));
    expect(await installer.latestVersionSource.latestVersion(io), isNull);
    expect(io.npmPackages, ['@agentclientprotocol/codex-acp']);
  });

  test('Codex CLI package is unchanged', () {
    expect(const CodexExecutableCapability().npmPackage, '@openai/codex');
  });

  group('locateCodexAcpAdapter', () {
    test('returns bare name when not installed (fails closed)', () {
      expect(
        locateCodexAcpAdapter(
          environment: const {'PATH': '/usr/bin:/bin', 'HOME': '/home/u'},
          fileExists: (_) => false,
          isWindows: false,
        ),
        'codex-acp',
      );
    });

    test('prefers PATH hit', () {
      expect(
        locateCodexAcpAdapter(
          environment: const {'PATH': '/usr/bin:/opt/bin', 'HOME': '/home/u'},
          fileExists: (p) => p == '/opt/bin/codex-acp',
          isWindows: false,
        ),
        '/opt/bin/codex-acp',
      );
    });

    test('falls back to ~/.local/bin after install', () {
      expect(
        locateCodexAcpAdapter(
          environment: const {'PATH': '/usr/bin', 'HOME': '/home/u'},
          fileExists: (p) => p == '/home/u/.local/bin/codex-acp',
          isWindows: false,
        ),
        '/home/u/.local/bin/codex-acp',
      );
    });

    test('returns TeamPilot node prefix path when only that file exists', () {
      expect(
        locateCodexAcpAdapter(
          environment: const {'PATH': '/usr/bin', 'HOME': '/home/u'},
          fileExists: (p) =>
              p ==
              '/home/u/.local/share/com.hhoa.teampilot/toolchain/node/current/bin/codex-acp',
          isWindows: false,
        ),
        '/home/u/.local/share/com.hhoa.teampilot/toolchain/node/current/bin/codex-acp',
      );
    });

    test('locator is never an installer: lookup does not install', () {
      var probes = 0;
      final cap = CodexAcpCapability(
        locateAdapter: (_) => locateCodexAcpAdapter(
          environment: const {'PATH': '/usr/bin', 'HOME': '/home/u'},
          fileExists: (_) {
            probes++;
            return false;
          },
          isWindows: false,
        ),
      );
      expect(cap.agentExecutable('/usr/bin/codex'), 'codex-acp');
      expect(probes, greaterThan(0));
    });
  });
}

final class _StubReleases implements AcpAdapterReleaseSource {
  _StubReleases(this.version);

  final String? version;
  final requested = <String>[];

  @override
  Future<AcpAdapterRelease?> releaseFor(String registryId) async {
    requested.add(registryId);
    final version = this.version;
    return version == null
        ? null
        : AcpAdapterRelease(id: registryId, version: version);
  }
}

final class _NullIo implements LatestVersionIo {
  const _NullIo();

  @override
  Future<String?> npmView(String package) async => null;

  @override
  Future<String?> httpGetText(Uri uri) async => null;
}

final class _RecordingIo implements LatestVersionIo {
  final npmPackages = <String>[];

  @override
  Future<String?> npmView(String package) async {
    npmPackages.add(package);
    return null;
  }

  @override
  Future<String?> httpGetText(Uri uri) async => null;
}
