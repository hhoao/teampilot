import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

/// Isolates one Doubao seat and forwards the member model and effort. The
/// adapter reads these on the next `doubao -p` invocation.
final class DoubaoSessionHomeMaterializer implements SessionHomeMaterializer {
  const DoubaoSessionHomeMaterializer();

  static const sessionDirEnvKey = 'DOUBAO_SESSION_DIR';

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    final delegate = ctx.paths;
    final configDir = delegate.sessionToolDir(
      ctx.scope.workspaceId,
      ctx.scope.sessionId,
      const AgentId('doubao').value,
      memberId: ctx.scope.memberId,
    );
    await delegate.fs.ensureDir(configDir);
    final environment = <String, String>{sessionDirEnvKey: configDir};
    final effort = ctx.member?.effort.trim() ?? '';
    if (effort.isNotEmpty) environment['DOUBAO_EFFORT'] = effort;
    final model = ctx.member?.model.trim() ?? '';
    if (model.isNotEmpty) environment['DOUBAO_MODEL'] = model;
    return SessionHomeContribution(environment: environment);
  }
}
