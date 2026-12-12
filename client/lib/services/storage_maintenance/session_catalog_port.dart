import '../../models/app_session.dart';
import '../../models/workspace.dart';
import '../../repositories/session_repository.dart';

/// The narrow slice of [SessionRepository] that storage maintenance needs.
///
/// Keeping it narrow lets the scan and cleanup services be tested with a fake
/// catalog instead of a repository wired to a real home plane.
abstract interface class SessionCatalogPort {
  Future<List<Workspace>> loadWorkspaces();

  Future<List<AppSession>> loadSessionsForWorkspace(String workspaceId);

  /// Removes the session directory and syncs the manifest / sidebar index.
  Future<void> deleteSession(String sessionId);
}

class SessionRepositoryCatalog implements SessionCatalogPort {
  SessionRepositoryCatalog(this._repository);

  final SessionRepository _repository;

  @override
  Future<List<Workspace>> loadWorkspaces() => _repository.loadWorkspaces();

  @override
  Future<List<AppSession>> loadSessionsForWorkspace(String workspaceId) =>
      _repository.loadSessionsForWorkspace(workspaceId);

  @override
  Future<void> deleteSession(String sessionId) =>
      _repository.deleteSession(sessionId);
}
