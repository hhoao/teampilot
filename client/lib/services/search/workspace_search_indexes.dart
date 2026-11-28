import 'package:ai_message_core/ai_message_core.dart';

import '../../models/workspace.dart';
import '../file_tree/workspace_file_index.dart';
import '../chat/session/workspace_session_content_index.dart';
import '../storage/home_storage.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';

/// App-wide holder for the workspace search indexes — file names
/// ([WorkspaceFileIndexRegistry]) and session transcript content
/// ([WorkspaceSessionContentIndex]) — shared by the Search dialog and the
/// compose `@`-mention picker so each workspace root is indexed once.
///
/// Indexes are scoped to the owning runtime (one instance per home plane, its
/// lifetime bounded by the plane): [clear] drops them on a same-identity
/// transport rebind, while a plane change disposes the whole owner. A
/// workspace tab closing drops just that workspace ([disposeWorkspace]); each
/// index also self-freshens via root mtime / transcript cache token + TTL, so
/// no filesystem watch is kept here.
class WorkspaceSearchIndexes {
  WorkspaceSearchIndexes({
    required HomeStorage storage,
    required AgentCapabilityCatalog registry,
  }) : _storage = storage,
       _registry = registry;

  final HomeStorage _storage;
  final AgentCapabilityCatalog _registry;

  final WorkspaceFileIndexRegistry _fileIndexes = WorkspaceFileIndexRegistry();
  final Map<String, WorkspaceSessionContentIndex> _contentByWorkspace = {};

  /// Chat-history messages keyed by the transcript cache token. Bound after
  /// [AiHistoryLoader] exists so warm can skip a second adapter parse.
  List<AiMessage>? Function({
    required String sessionId,
    required String memberId,
    required String token,
  })?
  cachedHistoryMessages;

  /// Shared fuzzy file-name index for [root], built lazily on first use.
  WorkspaceFileIndex fileIndexFor(String root) =>
      _fileIndexes.indexFor(root, _storage.fs);

  /// Shared transcript content index for [workspaceId], built lazily against
  /// the current home storage backend.
  WorkspaceSessionContentIndex contentIndexFor(String workspaceId) {
    return _contentByWorkspace.putIfAbsent(workspaceId.trim(), () {
      final fs = _storage.fs;
      return WorkspaceSessionContentIndex(
        fs: fs,
        layout: RuntimeLayout(teampilotRoot: _storage.paths.basePath, fs: fs),
        appDataRoot: _storage.appDataRoot,
        registry: _registry,
        executionCapabilities: _registry.executionCapabilities,
        cachedHistoryMessages:
            ({required sessionId, required memberId, required token}) =>
                cachedHistoryMessages?.call(
                  sessionId: sessionId,
                  memberId: memberId,
                  token: token,
                ),
      );
    });
  }

  /// Drops the indexes for [workspace] when its editor tab closes.
  void disposeWorkspace(Workspace workspace) {
    for (final folder in workspace.folders) {
      _fileIndexes.remove(folder.path);
    }
    _contentByWorkspace.remove(workspace.workspaceId.trim())?.dispose();
  }

  /// Drops every index bound to the current transport.
  ///
  /// Called on a same-identity transport rebind: the plane and its value caches
  /// survive, but indexes that captured the old `fs` must be rebuilt against
  /// the new one. An identity change disposes the whole runtime instead.
  void clear() {
    _fileIndexes.clear();
    for (final index in _contentByWorkspace.values) {
      index.dispose();
    }
    _contentByWorkspace.clear();
  }
}
