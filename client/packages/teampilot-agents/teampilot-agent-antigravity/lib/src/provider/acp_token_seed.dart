import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// The Antigravity ACP server's OAuth token file, relative to `GEMINI_HOME`.
const antigravityAcpTokenFileName = 'acp_token.json';

/// Filesystem-safe form of an app-provider row id inside
/// `<basePath>/cli-login/antigravity/`.
String antigravityLoginSegment(String id) =>
    id.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');

/// Copies the first available Antigravity ACP OAuth token into an isolated
/// session home.
///
/// The adapter stores its consumer token at
/// `$GEMINI_HOME/antigravity-acp/acp_token.json`. That store is file-only on
/// Linux and Windows, while every TeamPilot ACP session spawns with its own
/// isolated `GEMINI_HOME`. Without this copy a host that is already signed in
/// still gets an interactive browser OAuth prompt from `session/new`, which
/// blocks until the request times out.
///
/// [sources] are absolute token paths on the control plane, in preference
/// order: TeamPilot's persistent sign-in directory first, then the bare host
/// `~/.gemini` token for users who authenticated with the adapter directly.
/// [workFs] and [workPathContext] write the session's isolated home. Returns
/// false when no source has a token.
Future<bool> copyAntigravityAcpToken({
  required AgentFileSystem sourceFs,
  required List<String> sources,
  required AgentWritableFileSystem workFs,
  required p.Context workPathContext,
  required String sessionHome,
}) async {
  for (final source in sources) {
    final bytes = await sourceFs.readBytes(source);
    if (bytes == null || bytes.isEmpty) continue;
    final destination = workPathContext.join(
      sessionHome,
      '.gemini',
      'antigravity-acp',
      antigravityAcpTokenFileName,
    );
    await workFs.ensureDir(workPathContext.dirname(destination));
    final atomic = workFs;
    if (atomic is AgentBytesAtomicWriter) {
      // 0600: the file carries a refresh token.
      await atomic.atomicWriteBytes(destination, bytes, mode: 0x180);
    } else {
      await workFs.writeBytes(destination, bytes);
    }
    return true;
  }
  return false;
}
