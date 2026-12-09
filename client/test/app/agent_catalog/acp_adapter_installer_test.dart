import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('npm ACP adapters satisfy the neutral contract', () async {
    const claude = ClaudeAcpAdapterInstaller();
    const codex = CodexAcpAdapterInstaller();
    expect(claude, isA<AcpAdapterInstaller>());
    expect(codex, isA<AcpAdapterInstaller>());
    expect(claude.adapterJobTarget, ClaudeAcpAdapterInstaller.jobTarget);
    expect(codex.adapterJobTarget, CodexAcpAdapterInstaller.jobTarget);
    expect(await claude.resolveInstalledPath(), isNull);
    expect(
      await claude.latestVersionSource.latestVersion(const _NullIo()),
      isNull,
    );
  });
}

final class _NullIo implements LatestVersionIo {
  const _NullIo();

  @override
  Future<String?> npmView(String package) async => null;

  @override
  Future<String?> httpGetText(Uri uri) async => null;
}
