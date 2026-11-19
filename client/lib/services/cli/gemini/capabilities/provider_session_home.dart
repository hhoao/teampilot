import 'package:teampilot_common/agent_id.dart';

import '../../registry/capabilities/provider_session_home.dart';

/// Gemini writes only the isolated config dir; credentials reach the CLI
/// through the ACP environment.
final class GeminiSessionHomeMaterializer implements SessionHomeMaterializer {
  const GeminiSessionHomeMaterializer();

  static const configDirEnvKey = 'GEMINI_CONFIG_DIR';

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    final delegate = ctx.paths;
    final configDir = delegate.sessionToolDir(
      ctx.scope.workspaceId,
      ctx.scope.sessionId,
      const AgentId('gemini').value,
      memberId: ctx.scope.memberId,
    );
    await delegate.fs.ensureDir(configDir);
    return SessionHomeContribution(environment: {configDirEnvKey: configDir});
  }
}
