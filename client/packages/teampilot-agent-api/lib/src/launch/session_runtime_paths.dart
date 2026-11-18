import 'package:path/path.dart' as p;

/// The path slice a CLI needs to locate its own runtime state for a session.
///
/// The app's `RuntimeLayout` implements it, so CLI helpers never take the whole
/// host layout.
abstract interface class SessionRuntimePaths {
  p.Context get pathContext;

  String sessionRuntimeToolDir(
    String workspaceId,
    String sessionId,
    String tool, {
    String? memberId,
  });
}
