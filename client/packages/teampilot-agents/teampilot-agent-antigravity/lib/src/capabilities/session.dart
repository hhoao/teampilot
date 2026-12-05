import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:path/path.dart' as p;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

final class AntigravityCliSessionCapability extends NoopCliSessionCapability {
  const AntigravityCliSessionCapability();

  @override
  List<String> get configDirEnvKeys => const [
    'HOME',
    'USERPROFILE',
    'GEMINI_HOME',
  ];

  String _home(
    RuntimeLayout layout,
    AgentId tool, {
    required String workspaceId,
    required String sessionId,
    String? memberId,
  }) => p.join(
    layout.sessionRuntimeToolDir(
      workspaceId,
      sessionId,
      tool.value,
      memberId: memberId,
    ),
    'home',
  );

  @override
  String? sessionIsolatedHomeRoot(
    RuntimeLayout layout,
    AgentId tool, {
    required String workspaceId,
    required String sessionId,
    String? memberId,
    String? teamId,
  }) => _home(
    layout,
    tool,
    workspaceId: workspaceId,
    sessionId: sessionId,
    memberId: memberId,
  );

  @override
  String sessionConfigDir(
    RuntimeLayout layout,
    AgentId tool, {
    required String workspaceId,
    required String sessionId,
    String? memberId,
    String? teamId,
  }) => p.join(
    _home(
      layout,
      tool,
      workspaceId: workspaceId,
      sessionId: sessionId,
      memberId: memberId,
    ),
    '.gemini',
    'config',
  );

  @override
  Future<String> prepareSessionIsolatedHome({
    required AgentWritableFileSystem fs,
    required String canonicalHome,
  }) async {
    await fs.ensureDir(canonicalHome);
    return canonicalHome;
  }
}
