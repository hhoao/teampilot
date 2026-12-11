import '../session_cleanup_capability.dart';

/// A CLI that only needs to declare disposable paths, with no cleanup work of
/// its own when a workspace/session tree is deleted.
final class DeclaredSessionCleanupCapability
    implements SessionCleanupCapability {
  const DeclaredSessionCleanupCapability({
    this.disposableLogPaths = const [],
    this.disposableCachePaths = const [],
    this.protectedRuntimePaths = const [],
  });

  @override
  final List<String> disposableLogPaths;
  @override
  final List<String> disposableCachePaths;
  @override
  final List<String> protectedRuntimePaths;

  @override
  bool get preventsTreeDeletionOnFailure => false;

  @override
  Future<void> cleanup(SessionCleanupContext context) async {}
}
