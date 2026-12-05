import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../provider/codex_project_trust_toml.dart';

final class CodexWorkspaceTrustCapability implements WorkspaceTrustCapability {
  const CodexWorkspaceTrustCapability();

  @override
  Future<void> provisionWorkspace(WorkspaceTrustContext context) async {
    final fs = context.fs;
    final configRoot = context.configRoot.trim();
    if (configRoot.isEmpty) return;
    await fs.ensureDir(configRoot);
    final configPath = fs.pathContext.join(configRoot, 'config.toml');
    final existing = await fs.readString(configPath) ?? '';
    final keys = await agentCollectTrustedProjectKeys(
      fs: fs,
      usesPosixPaths: context.usesPosixPaths,
      directories: context.directories,
    );
    final updated = CodexProjectTrustToml.applyTrustedDirectories(
      existing,
      keys,
      usesPosixPaths: context.usesPosixPaths,
    );
    if (updated == existing.trim()) return;
    await fs.atomicWrite(configPath, updated);
  }
}
