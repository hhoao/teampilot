import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';

void main() {
  test('installer reports the adapter npm package and executable', () {
    const installer = ClaudeAcpAdapterInstaller();
    expect(installer.npmPackage, '@agentclientprotocol/claude-agent-acp');
    expect(installer.executableName, 'claude-agent-acp');
    expect(installer.displayName, 'Claude ACP adapter');
    expect(installer.executableName, ClaudeAcpCapability.adapterName);
  });

  test('latest version comes from the registry when available', () async {
    final installer = ClaudeAcpAdapterInstaller(
      releases: _StubReleases('0.114.0'),
    );
    expect(
      await installer.latestVersionSource.latestVersion(const _NullIo()),
      '0.114.0',
    );
  });

  test('latest version falls back to npm without a registry source', () async {
    final io = _RecordingIo();
    expect(
      await const ClaudeAcpAdapterInstaller().latestVersionSource.latestVersion(
        io,
      ),
      isNull,
    );
    expect(io.npmPackages, ['@agentclientprotocol/claude-agent-acp']);
  });

  test('latest version asks the registry for claude-acp', () async {
    final source = _StubReleases('0.114.0');
    await ClaudeAcpAdapterInstaller(
      releases: source,
    ).latestVersionSource.latestVersion(const _NullIo());
    expect(source.requested, ['claude-acp']);
  });

  test('latest version falls back to npm when the registry has no entry', () async {
    final io = _RecordingIo();
    final installer = ClaudeAcpAdapterInstaller(releases: _StubReleases(null));
    expect(await installer.latestVersionSource.latestVersion(io), isNull);
    expect(io.npmPackages, ['@agentclientprotocol/claude-agent-acp']);
  });

  test('Claude Code package is unchanged', () {
    expect(
      const ClaudeExecutableCapability().npmPackage,
      '@anthropic-ai/claude-code',
    );
  });

  group('locateClaudeAcpAdapter', () {
    test('returns bare name when not installed (fails closed)', () {
      expect(
        locateClaudeAcpAdapter(
          environment: const {'PATH': '/usr/bin:/bin', 'HOME': '/home/u'},
          fileExists: (_) => false,
          isWindows: false,
        ),
        'claude-agent-acp',
      );
    });

    test('prefers PATH hit', () {
      expect(
        locateClaudeAcpAdapter(
          environment: const {'PATH': '/usr/bin:/opt/bin', 'HOME': '/home/u'},
          fileExists: (p) => p == '/opt/bin/claude-agent-acp',
          isWindows: false,
        ),
        '/opt/bin/claude-agent-acp',
      );
    });

    test('falls back to ~/.local/bin after install', () {
      expect(
        locateClaudeAcpAdapter(
          environment: const {'PATH': '/usr/bin', 'HOME': '/home/u'},
          fileExists: (p) => p == '/home/u/.local/bin/claude-agent-acp',
          isWindows: false,
        ),
        '/home/u/.local/bin/claude-agent-acp',
      );
    });

    test('returns TeamPilot node prefix path when only that file exists', () {
      expect(
        locateClaudeAcpAdapter(
          environment: const {'PATH': '/usr/bin', 'HOME': '/home/u'},
          fileExists: (p) =>
              p ==
              '/home/u/.local/share/com.hhoa.teampilot/toolchain/node/current/bin/claude-agent-acp',
          isWindows: false,
        ),
        '/home/u/.local/share/com.hhoa.teampilot/toolchain/node/current/bin/claude-agent-acp',
      );
    });

    test('locator is never an installer: lookup does not install', () {
      var probes = 0;
      final cap = ClaudeAcpCapability(
        locateAdapter: (_) => locateClaudeAcpAdapter(
          environment: const {'PATH': '/usr/bin', 'HOME': '/home/u'},
          fileExists: (_) {
            probes++;
            return false;
          },
          isWindows: false,
        ),
      );
      expect(cap.agentExecutable('/usr/bin/claude'), 'claude-agent-acp');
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
