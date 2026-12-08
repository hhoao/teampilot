import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/models/agent_identity.dart';
import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:uuid/uuid.dart';

import '../models/workspace.dart';
import '../models/workspace_topology.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../models/workspace_folder.dart';
import '../models/app_session.dart';
import '../models/acp_session_selection.dart';
import '../models/session_list_entry.dart';
import '../models/session_continue_overrides.dart';
import '../models/member_instance.dart';
import '../models/session_member_binding.dart';
import '../services/io/filesystem.dart';
import '../services/chat/launch/session/session_member_cli_locks.dart';
import '../services/chat/session/session_team_counter.dart';
import '../services/chat/launch/session/launch_acp_policy.dart';
import '../services/chat/launch/session/member_acp_stamp.dart';
import '../services/chat/launch/session/team_session_member_plan.dart';
import '../services/storage/home_runtime_identity.dart';
import '../services/storage/home_storage.dart';
import '../services/storage/plane_snapshot_cache.dart';
import '../services/storage/work_target_canonicalizer.dart';
import '../services/workspace/target_liveness.dart';
import '../services/workspace/workspace_icon_service.dart';
import '../services/workspace/workspace_icon_storage.dart';
import '../services/workspace/workspace_target_remap.dart';
import '../services/chat/session/session_lifecycle_service.dart';
import '../services/cli/agent_capability_catalog.dart';
import '../services/provider/workspace_trust_provisioner.dart';
import '../utils/logging/logger.dart';
import '../utils/workspace/workspace_path_utils.dart';
import '../utils/session/workspace_sessions.dart';
import 'session_list_index_store.dart';
import 'session_repository_fs.dart';
import 'workspace_index_store.dart';
import '../services/storage/storage_failure.dart';

class SessionRepository {
  SessionRepository({
    String? rootDir,
    required HomeStorage storage,
    SessionLifecycleService? lifecycleService,
    required AgentCapabilityCatalog registry,
    Iterable<SessionCleanupCapability> cleanupCapabilities = const [],
  }) : _rootOverride = rootDir,
       _storage = storage,
       _lifecycleService = lifecycleService,
       _registry = registry,
       _cleanupCapabilities = List.unmodifiable(cleanupCapabilities);

  final String? _rootOverride;
  final HomeStorage _storage;
  final SessionLifecycleService? _lifecycleService;
  final AgentCapabilityCatalog _registry;
  final List<SessionCleanupCapability> _cleanupCapabilities;

  /// Home storage plane this repository reads and writes through.
  HomeStorage get storage => _storage;

  final _sessionFileLocks = LockPool();
  late final PlaneSnapshotCache<Workspace> _workspaceIndexCache =
      PlaneSnapshotCache<Workspace>(plane: _planeIdentity);

  /// Identity of the plane this repository is currently reading.
  ///
  /// An explicit [rootDir] (tests) is its own plane; otherwise the published
  /// home context identifies it. Read synchronously so a load captures the
  /// plane before its first `await` and can reject results that a swap
  /// retired mid-flight.
  HomeRuntimeIdentity _planeIdentity() {
    final rootOverride = _rootOverride;
    if (rootOverride != null) {
      return HomeRuntimeIdentity(
        targetId: RuntimeTarget.localId,
        appDataRoot: rootOverride,
      );
    }
    final context = _storage.context;
    return HomeRuntimeIdentity(
      targetId: context.target.id,
      appDataRoot: context.appDataRoot,
    );
  }

  List<Workspace> _rememberWorkspacesIndex(
    List<Workspace> workspaces, {
    HomeRuntimeIdentity? forPlane,
  }) {
    return _workspaceIndexCache.write([
      for (final workspace in workspaces)
        _withInferredMemberPlacementInit(workspace),
    ], forPlane: forPlane);
  }

  /// Incremental mirror of [Workspace] into the in-memory index cache and the
  /// workspaces-index.json snapshot. Mutations call this so the fast boot path
  /// (loadWorkspacesIndex) never returns a stale workspace.
  Future<void> _rememberWorkspace(Workspace workspace) async {
    final current = _workspaceIndexCache.snapshot;
    if (current != null) {
      final inferred = _withInferredMemberPlacementInit(workspace);
      final exists = current.any(
        (existing) => existing.workspaceId == workspace.workspaceId,
      );
      _workspaceIndexCache.write(
        exists
            ? [
                for (final existing in current)
                  if (existing.workspaceId == workspace.workspaceId)
                    inferred
                  else
                    existing,
              ]
            : [...current, inferred],
      );
    }
    await WorkspaceIndexStore(await _fs()).upsert(workspace);
  }

  /// Incremental removal from the in-memory index cache and the index snapshot.
  Future<void> _forgetWorkspace(String workspaceId) async {
    final current = _workspaceIndexCache.snapshot;
    if (current != null) {
      _workspaceIndexCache.write(
        current.where((existing) => existing.workspaceId != workspaceId),
      );
    }
    await WorkspaceIndexStore(await _fs()).remove(workspaceId);
  }

  Future<T> _withSessionFile<T>(String sessionId, Future<T> Function() fn) {
    return _sessionFileLocks.synchronized(sessionId, fn);
  }

  Future<SessionRepositoryFs> _fs() async {
    // Explicit rootDir override (tests) wins; otherwise the home control plane.
    if (_rootOverride != null) {
      return SessionRepositoryFs(
        teampilotRoot: _rootOverride,
        fs: _storage.fs,
        cleanupCapabilities: _cleanupCapabilities,
      );
    }
    final snap = _storage.context;
    return SessionRepositoryFs(
      teampilotRoot: snap.teampilotRoot,
      fs: snap.fs,
      layout: snap.workspace,
      cleanupCapabilities: _cleanupCapabilities,
    );
  }

  /// Public accessor for the repository filesystem binding.
  Future<SessionRepositoryFs> fs() => _fs();

  Future<Workspace?> _readManifest(
    SessionRepositoryFs fs,
    String workspaceId, {
    bool indexOnly = false,
  }) async {
    final total = Stopwatch()..start();
    final raw = await fs.readText(fs.manifestFile(workspaceId));
    final readMs = total.elapsedMilliseconds;
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is Map<String, Object?>) {
        final workspace = Workspace.fromJson(
          WorkspaceIndexStore.upgradeLegacyPrimaryPath(json),
        );
        final listSw = Stopwatch()..start();
        final sessionIds = indexOnly
            ? await fs.listSessionDirectoryIds(workspaceId)
            : await fs.listSessionIdsForWorkspace(workspaceId);
        final listMs = listSw.elapsedMilliseconds;
        if (readMs >= 50 || listMs >= 50) {
          appLogger.d(
            '[session-launch] readManifest '
            'workspace=$workspaceId indexOnly=$indexOnly '
            'readMs=$readMs listMs=$listMs sessions=${sessionIds.length}',
          );
        }
        // Migration: infer mixed placement init in-memory only when remembered
        // targets are non-empty and all host ids are still in the workspace.
        // Roster/lead is unavailable at load, so pass members: [] (lead check
        // vacuous). Disk is not rewritten here — next explicit placement save
        // persists the flag.
        return _withInferredMemberPlacementInit(
          workspace.copyWith(sessionIds: sessionIds),
        );
      }
    } on Object {
      // ignore
    }
    return null;
  }

  /// In-memory migration for mixed workspaces that already have valid pins.
  ///
  /// Skips teams with an explicit `false` entry (host-set / topology reset)
  /// so load-time infer does not undo a deliberate re-confirm requirement.
  static Workspace _withInferredMemberPlacementInit(Workspace workspace) {
    if (workspaceTopologyOf(workspace.folders) != WorkspaceTopology.mixed) {
      return workspace;
    }
    if (workspace.memberTargetsByTeam.isEmpty) return workspace;

    var nextInitialized = workspace.memberPlacementInitializedByTeam;
    var changed = false;
    for (final entry in workspace.memberTargetsByTeam.entries) {
      final teamId = entry.key.trim();
      if (teamId.isEmpty) continue;
      // Missing key → eligible for migration infer.
      // Explicit true → already initialized.
      // Explicit false → host-set reset; do not re-infer.
      if (nextInitialized.containsKey(teamId)) continue;
      final targets = rememberedMemberTargets(
        workspace.memberTargetsByTeam,
        teamId,
      );
      if (!inferMemberPlacementInitialized(
        folders: workspace.folders,
        members: const [],
        targets: targets,
        alreadyInitialized: false,
      )) {
        continue;
      }
      if (!changed) {
        nextInitialized = Map<String, bool>.from(nextInitialized);
        changed = true;
      }
      nextInitialized[teamId] = true;
    }
    if (!changed) return workspace;
    return workspace.copyWith(
      memberPlacementInitializedByTeam: nextInitialized,
    );
  }

  Future<void> _writeManifest(
    SessionRepositoryFs fs,
    Workspace workspace,
  ) async {
    await fs.ensureWorkspaceDir(workspace.workspaceId);
    final withoutSessions = workspace.copyWith(sessionIds: const []);
    await fs.writeText(
      fs.manifestFile(workspace.workspaceId),
      const JsonEncoder.withIndent('  ').convert(withoutSessions.toJson()),
    );
  }

  static bool _sameWorkspaceIds(
    List<String> diskIds,
    List<Workspace> snapshot,
  ) {
    if (diskIds.length != snapshot.length) return false;
    final diskSet = diskIds.toSet();
    return snapshot.every(
      (workspace) => diskSet.contains(workspace.workspaceId),
    );
  }

  Future<List<Workspace>> loadWorkspaces() async {
    final fs = await _fs();
    return _loadWorkspaces(indexOnly: false, fs: fs);
  }

  /// Manifest + session directory names only — no per-session JSON reads.
  ///
  /// Reads [workspaces-index.json] when present and workspace ids still match
  /// disk; otherwise rebuilds the snapshot from per-workspace manifests.
  Future<List<Workspace>> loadWorkspacesIndex() async {
    // Capture the plane before any `await`: the read and the index write below
    // must stay on one plane even if a home swap lands mid-load.
    final plane = _planeIdentity();
    final cached = _workspaceIndexCache.snapshot;
    if (cached != null) {
      appLogger.i(
        '[boot] loadWorkspacesIndex from memory count=${cached.length}',
      );
      return cached;
    }
    final fs = await _fs();
    final store = WorkspaceIndexStore(fs);
    final readSw = Stopwatch()..start();
    final snapshot = await store.tryRead();
    final readMs = readSw.elapsedMilliseconds;
    if (snapshot != null) {
      appLogger.i(
        '[boot] loadWorkspacesIndex from snapshot count=${snapshot.length} '
        'read=${readMs}ms (validate deferred)',
      );
      unawaited(_revalidateWorkspacesIndexSnapshot(fs, store, snapshot, plane));
      return _rememberWorkspacesIndex(snapshot, forPlane: plane);
    } else {
      appLogger.i(
        '[boot] loadWorkspacesIndex rebuilding snapshot read=${readMs}ms',
      );
    }
    final workspaces = await _loadWorkspaces(indexOnly: true, fs: fs);
    await store.writeAll(workspaces);
    return _rememberWorkspacesIndex(workspaces, forPlane: plane);
  }

  Future<void> _revalidateWorkspacesIndexSnapshot(
    SessionRepositoryFs fs,
    WorkspaceIndexStore store,
    List<Workspace> snapshot,
    HomeRuntimeIdentity plane,
  ) async {
    // The snapshot is returned before this runs. A home that disappears
    // (test temp dir, or a swap) must not surface as an unhandled async error.
    try {
      final validateSw = Stopwatch()..start();
      final diskIds = await fs.listWorkspaceIds();
      final validateMs = validateSw.elapsedMilliseconds;
      if (_sameWorkspaceIds(diskIds, snapshot)) {
        appLogger.i('[boot] loadWorkspacesIndex validate ok +${validateMs}ms');
        return;
      }
      appLogger.i(
        '[boot] loadWorkspacesIndex snapshot stale '
        'disk=${diskIds.length} index=${snapshot.length} '
        'validate=${validateMs}ms',
      );
      final workspaces = await _loadWorkspaces(indexOnly: true, fs: fs);
      await store.writeAll(workspaces);
      _rememberWorkspacesIndex(workspaces, forPlane: plane);
    } on FileSystemException catch (error) {
      appLogger.w('[boot] loadWorkspacesIndex validate skipped: $error');
    }
  }

  /// Scans workspace manifests on [fs].
  ///
  /// Callers that write the result to a plane-scoped cache pass the
  /// filesystem they captured together with that plane, so the scan and the
  /// index write cannot straddle a home swap.
  Future<List<Workspace>> _loadWorkspaces({
    required bool indexOnly,
    SessionRepositoryFs? fs,
  }) async {
    final boundFs = fs ?? await _fs();
    final workspaceIds = await boundFs.listWorkspaceIds();
    final workspaces = await Future.wait(
      workspaceIds.map(
        (workspaceId) =>
            _readManifest(boundFs, workspaceId, indexOnly: indexOnly),
      ),
    );
    return [
      for (final workspace in workspaces)
        if (workspace != null) workspace,
    ];
  }

  Future<List<AppSession>> loadSessions() async {
    final fs = await _fs();
    final workspaceIds = await fs.listWorkspaceIds();
    final mapsPerWorkspace = await Future.wait(
      workspaceIds.map(fs.listSessionJsonMapsForWorkspace),
    );
    final sessions = <AppSession>[];
    for (final maps in mapsPerWorkspace) {
      for (final json in maps) {
        try {
          sessions.add(_parseSession(json));
        } on Object {
          continue;
        }
      }
    }
    sessions.sort((a, b) {
      final au = a.updatedAt != 0 ? a.updatedAt : a.createdAt;
      final bu = b.updatedAt != 0 ? b.updatedAt : b.createdAt;
      return bu.compareTo(au);
    });
    return sessions;
  }

  Future<List<AppSession>> loadSessionsForWorkspace(String workspaceId) async {
    final fs = await _fs();
    final sessions = <AppSession>[];
    for (final json in await fs.listSessionJsonMapsForWorkspace(workspaceId)) {
      try {
        sessions.add(_parseSession(json));
      } on Object {
        continue;
      }
    }
    sessions.sort((a, b) {
      final au = a.updatedAt != 0 ? a.updatedAt : a.createdAt;
      final bu = b.updatedAt != 0 ? b.updatedAt : b.createdAt;
      return bu.compareTo(au);
    });
    return sessions;
  }

  /// Sidebar rows from [sessions-index.json] when it matches on-disk
  /// session directories; otherwise rebuilds from session documents.
  Future<List<AppSession>> loadSessionListForWorkspace(
    String workspaceId,
  ) async {
    final fs = await _fs();
    final store = SessionListIndexStore(fs, workspaceId);
    final dirIds = (await fs.listSessionDirectoryIds(workspaceId)).toSet();
    final snapshot = await store.tryRead();
    final snapshotIds = {for (final e in snapshot ?? const []) e.sessionId};
    if (snapshot != null && setEquals(snapshotIds, dirIds)) {
      return [for (final e in snapshot) e.toListSession(workspaceId)];
    }
    final maps = await fs.listSessionJsonMapsForWorkspace(workspaceId);
    final sessions = <AppSession>[];
    for (final json in maps) {
      try {
        sessions.add(_parseSession(json));
      } on Object {
        continue;
      }
    }
    await store.writeAll([
      for (final s in sessions) SessionListEntry.fromSession(s),
    ]);
    final writtenIds = {for (final s in sessions) s.sessionId};
    if (!setEquals(writtenIds, dirIds)) {
      appLogger.w(
        '[session-list-index] rebuild parity mismatch '
        'workspace=$workspaceId written=${writtenIds.length} '
        'dirs=${dirIds.length}',
      );
    }
    return [
      for (final s in sessions)
        SessionListEntry.fromSession(s).toListSession(workspaceId),
    ];
  }

  Future<AppSession?> loadSession(String workspaceId, String sessionId) async {
    final fs = await _fs();
    return _readSession(fs, workspaceId, sessionId);
  }

  /// Creates a new, independent workspace for [folders].
  ///
  /// Always writes a fresh manifest (no path-based reuse/merge — dedup and
  /// folder merging are owned by the workspace catalog at a higher layer).
  Future<Workspace> createWorkspace(
    List<WorkspaceFolder> folders, {
    String display = '',
  }) async {
    final fs = await _fs();
    final normalized = [
      for (final f in folders)
        if (f.path.trim().isNotEmpty)
          f.copyWith(
            path: normalizeWorkspacePath(
              f.path,
              usesPosixPaths: _storage.usesPosixPaths,
            ),
          ),
    ];
    if (normalized.isEmpty) {
      throw ArgumentError('createWorkspace requires at least one folder path');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final workspace = Workspace(
      workspaceId: const Uuid().v4(),
      folders: normalized,
      display: display.trim(),
      createdAt: now,
      updatedAt: now,
    );
    await _writeManifest(fs, workspace);
    await _rememberWorkspace(workspace);
    return workspace;
  }

  Future<Workspace?> updateWorkspaceMetadata(
    String workspaceId, {
    String? display,
    String? defaultProfileId,
    bool? rootSandboxEnvOptIn,
    bool? injectSessionSshMcp,
  }) async {
    final fs = await _fs();
    final existing = await _readManifest(fs, workspaceId);
    if (existing == null) return null;
    final now = DateTime.now().millisecondsSinceEpoch;
    final updated = existing.copyWith(
      display: display != null ? display.trim() : existing.display,
      defaultProfileId: defaultProfileId != null
          ? defaultProfileId.trim()
          : existing.defaultProfileId,
      folders: existing.folders,
      rootSandboxEnvOptIn: rootSandboxEnvOptIn ?? existing.rootSandboxEnvOptIn,
      injectSessionSshMcp: injectSessionSshMcp ?? existing.injectSessionSshMcp,
      updatedAt: now,
    );
    await _writeManifest(fs, updated);
    await _rememberWorkspace(updated);
    return updated;
  }

  Future<Workspace?> applyWorkspaceIcon(
    String workspaceId,
    WorkspaceIconRef icon,
  ) async {
    final fs = await _fs();
    final existing = await _readManifest(fs, workspaceId);
    if (existing == null) return null;
    final now = DateTime.now().millisecondsSinceEpoch;
    final workspaceDir = fs.workspaceDir(workspaceId);
    final iconService = WorkspaceIconService(
      storage: WorkspaceIconStorage(filesystem: fs.fs),
    );
    await iconService.deleteCustomFilesForTransition(
      workspaceDir: workspaceDir,
      workspaceId: workspaceId,
      previous: existing.icon,
      next: icon,
    );
    final updated = existing.copyWith(icon: icon, updatedAt: now);
    await _writeManifest(fs, updated);
    await _rememberWorkspace(updated);
    return updated;
  }

  Future<Workspace?> importCustomWorkspaceIcon(
    String workspaceId,
    String localSourcePath,
  ) async {
    final fs = await _fs();
    final existing = await _readManifest(fs, workspaceId);
    if (existing == null) return null;
    final now = DateTime.now().millisecondsSinceEpoch;
    final workspaceDir = fs.workspaceDir(workspaceId);
    final iconService = WorkspaceIconService(
      storage: WorkspaceIconStorage(filesystem: fs.fs),
    );
    final customIcon = await iconService.importCustomFromLocalFile(
      workspaceDir: workspaceDir,
      workspaceId: workspaceId,
      localSourcePath: localSourcePath,
    );
    await iconService.deleteCustomFilesForTransition(
      workspaceDir: workspaceDir,
      workspaceId: workspaceId,
      previous: existing.icon,
      next: customIcon,
    );
    final updated = existing.copyWith(icon: customIcon, updatedAt: now);
    await _writeManifest(fs, updated);
    await _rememberWorkspace(updated);
    return updated;
  }

  /// Replace a workspace's folders wholesale (path + per-folder targetId).
  /// Used by the workspace target picker to move a workspace onto another
  /// machine (sets [WorkspaceFolder.targetId] on all folders).
  Future<Workspace?> updateWorkspaceFolders(
    String workspaceId,
    List<WorkspaceFolder> folders,
  ) async {
    final fs = await _fs();
    final existing = await _readManifest(fs, workspaceId);
    if (existing == null) return null;
    final now = DateTime.now().millisecondsSinceEpoch;
    final nextFolders = [
      for (final f in folders)
        if (f.path.trim().isNotEmpty)
          f.copyWith(
            path: normalizeWorkspacePath(
              f.path,
              usesPosixPaths: _storage.usesPosixPaths,
            ),
          ),
    ];
    final previousTopology = workspaceTopologyOf(existing.folders);
    final previousTargetIds = workspaceTargetIds(existing.folders);
    final nextTopology = workspaceTopologyOf(nextFolders);
    final nextTargetIds = workspaceTargetIds(nextFolders);
    final becameMixed =
        previousTopology != WorkspaceTopology.mixed &&
        nextTopology == WorkspaceTopology.mixed;
    final targetSetChanged = !_sameTargetIdSet(
      previousTargetIds,
      nextTargetIds,
    );
    final foldersChanged = !listEquals(nextFolders, existing.folders);
    final mixedInvolved =
        previousTopology == WorkspaceTopology.mixed ||
        nextTopology == WorkspaceTopology.mixed;
    final nextInitialized =
        (becameMixed || targetSetChanged || (foldersChanged && mixedInvolved))
        ? <String, bool>{
            for (final teamId in existing.memberTargetsByTeam.keys)
              if (teamId.trim().isNotEmpty) teamId.trim(): false,
          }
        : existing.memberPlacementInitializedByTeam;
    final updated = existing.copyWith(
      folders: nextFolders,
      memberPlacementInitializedByTeam: nextInitialized,
      updatedAt: now,
    );
    await _writeManifest(fs, updated);
    await _rememberWorkspace(updated);
    return updated;
  }

  static bool _sameTargetIdSet(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    return Set<String>.from(a).containsAll(b);
  }

  /// Persists remembered mixed-workspace machine pins for a team.
  Future<Workspace?> updateWorkspaceMemberTargets(
    String workspaceId,
    String teamId, {
    required MemberTargetAssignments targets,
  }) async {
    return _updateWorkspaceMemberTargetsAndInit(
      workspaceId,
      teamId,
      targets: targets,
      markInitialized: false,
    );
  }

  /// Persists member targets and marks placement initialized for [teamId].
  ///
  /// Returns the updated [Workspace] manifest (or `null` when the workspace
  /// does not exist) so callers can patch in-memory snapshots without a full
  /// disk rescan.
  Future<Workspace?> updateWorkspaceMemberPlacement(
    String workspaceId,
    String teamId, {
    required MemberTargetAssignments targets,
  }) async {
    return _updateWorkspaceMemberTargetsAndInit(
      workspaceId,
      teamId,
      targets: targets,
      markInitialized: true,
    );
  }

  Future<Workspace?> _updateWorkspaceMemberTargetsAndInit(
    String workspaceId,
    String teamId, {
    required MemberTargetAssignments targets,
    required bool markInitialized,
  }) async {
    final trimmedTeam = teamId.trim();
    if (trimmedTeam.isEmpty) return null;
    final fs = await _fs();
    final existing = await _readManifest(fs, workspaceId);
    if (existing == null) return null;
    final now = DateTime.now().millisecondsSinceEpoch;
    final nextByTeam = Map<String, MemberTargetAssignments>.from(
      existing.memberTargetsByTeam,
    );
    final normalized = <String, String>{};
    for (final entry in targets.entries) {
      final memberId = entry.key.trim();
      final targetId = entry.value.trim();
      if (memberId.isEmpty || targetId.isEmpty) continue;
      normalized[memberId] = targetId;
    }
    if (normalized.isEmpty) {
      nextByTeam.remove(trimmedTeam);
    } else {
      nextByTeam[trimmedTeam] = normalized;
    }
    var nextInitialized = existing.memberPlacementInitializedByTeam;
    if (markInitialized) {
      nextInitialized = Map<String, bool>.from(nextInitialized)
        ..[trimmedTeam] = true;
    }
    final updated = existing.copyWith(
      memberTargetsByTeam: nextByTeam,
      memberPlacementInitializedByTeam: nextInitialized,
      updatedAt: now,
    );
    await _writeManifest(fs, updated);
    await _rememberWorkspace(updated);
    return updated;
  }

  Future<({Workspace workspace, List<AppSession> sessions})>
  remapWorkspaceTarget(
    String workspaceId, {
    required String fromTargetId,
    required String toTargetId,
    required TargetLiveness liveness,
  }) async {
    final from = fromTargetId.trim();
    final to = toTargetId.trim();
    if (from.isEmpty || to.isEmpty) {
      throw ArgumentError('fromTargetId and toTargetId must be non-empty');
    }
    final fs = await _fs();
    final existing = await _readManifest(fs, workspaceId);
    if (existing == null) {
      throw StateError('Workspace "$workspaceId" not found');
    }
    final sessions = await loadSessionsForWorkspace(workspaceId);
    if (!WorkspaceTargetRemap.usesTarget(
      folders: existing.folders,
      memberTargetsByTeam: existing.memberTargetsByTeam,
      sessions: sessions,
      targetId: from,
    )) {
      throw StateError('Nothing to remap for target "$from"');
    }
    if (from != to && !await liveness.isAlive(to)) {
      throw StateError('Destination target "$to" is not available');
    }

    final applied = WorkspaceTargetRemap.apply(
      folders: existing.folders,
      memberTargetsByTeam: existing.memberTargetsByTeam,
      sessions: sessions,
      fromTargetId: from,
      toTargetId: to,
    );
    final now = DateTime.now().millisecondsSinceEpoch;
    final updated = existing.copyWith(
      folders: applied.folders,
      memberTargetsByTeam: applied.memberTargetsByTeam,
      updatedAt: now,
    );
    await _writeManifest(fs, updated);
    await _rememberWorkspace(updated);

    final writtenSessions = <AppSession>[];
    for (final session in applied.sessions) {
      final written = session.copyWith(updatedAt: now);
      writtenSessions.add(written);
      try {
        await _writeSession(fs, written);
      } on Object catch (error, stackTrace) {
        appLogger.e(
          '[workspace] remap session write failed '
          'workspace=$workspaceId session=${session.sessionId}',
          error: error,
          stackTrace: stackTrace,
        );
        rethrow;
      }
    }
    // Return the full session list — sessions that did not reference the
    // from target are unchanged but must still be present, or callers that
    // patch in-memory snapshots would drop them.
    final writtenById = {for (final s in writtenSessions) s.sessionId: s};
    final allSessions =
        [for (final s in sessions) writtenById[s.sessionId] ?? s]..sort((a, b) {
          final au = a.updatedAt != 0 ? a.updatedAt : a.createdAt;
          final bu = b.updatedAt != 0 ? b.updatedAt : b.createdAt;
          return bu.compareTo(au);
        });
    return (workspace: updated, sessions: allSessions);
  }

  /// Provisions trust metadata (git-root trusted projects) for [workspace].
  ///
  /// No longer called from mutation paths; background provisioning and the
  /// launch trust gate are owned by the workspace catalog.
  Future<void> provisionWorkspaceTrust(Workspace workspace) async {
    final fs = await _fs();
    final layout = RuntimeLayout(teampilotRoot: fs.teampilotRoot, fs: fs.fs);
    await WorkspaceTrustProvisioner(
      layout: layout,
      fs: fs.fs,
      storage: _storage,
      registry: _registry,
    ).provisionWorkspace(
      workspaceId: workspace.workspaceId,
      directories: workspace.folderPaths,
    );
  }

  Future<({Filesystem fs, RuntimeLayout layout})> _counterContext() async {
    if (_rootOverride == null) {
      final snap = _storage.context;
      return (fs: snap.fs, layout: snap.layout);
    }
    final fs = _storage.fs;
    return (
      fs: fs,
      layout: RuntimeLayout(teampilotRoot: _rootOverride, fs: fs),
    );
  }

  /// Creates a session record, returning it together with the workspace as
  /// persisted by the call (member pins are written when the team plan
  /// requires it, so callers can patch in-memory snapshots without a rescan).
  Future<({AppSession session, Workspace workspace})> createSession(
    String workspaceId, {
    String sessionTeam = '',
    SessionPurpose purpose = SessionPurpose.normal,
    String workflowId = '',
    List<TeamMemberConfig> rosterMembers = const [],
    Map<String, AgentId> memberClis = const {},
    AgentId? cli,
    String? provider,
    String? model,
    String? effort,
    String? acpMode,
    Map<String, String> acpConfig = const {},
    String? presetId,
    String? workingDirectory,
    String? fixedSessionId,
    String? expertKey,
    SessionContinueOverrides? continueOverrides,
    List<SessionMemberBinding>? members,
    Map<String, String>? memberTargets,
    Workspace? knownWorkspace,
    bool acp = false,
    MemberAcpSeed memberAcpSeed = alwaysAcpMemberSeed,
    LaunchSecurityPolicy acpPermission = LaunchSecurityPolicy.fullAccess,
  }) async {
    final total = Stopwatch()..start();
    var stepAt = total.elapsedMilliseconds;
    void mark(String name) {
      final now = total.elapsedMilliseconds;
      appLogger.d(
        '[session-launch] createSession.$name '
        'workspace=$workspaceId ms=${now - stepAt} totalMs=$now',
      );
      stepAt = now;
    }

    final fs = await _fs();
    mark('bind-fs');
    // Launch already has the workspace snapshot; skip re-reading every
    // session.json (listSessionIdsForWorkspace) — create only needs folders /
    // placement fields, and directory listing happens lazily on manifest read.
    Workspace? workspace =
        knownWorkspace != null && knownWorkspace.workspaceId == workspaceId
        ? knownWorkspace
        : null;
    if (workspace != null) {
      mark('reuse-workspace');
    } else {
      workspace = await _readManifest(fs, workspaceId, indexOnly: true);
      mark('read-manifest');
    }
    if (workspace == null) {
      throw StateError('Unknown workspaceId: $workspaceId');
    }
    final trimmedTeam = sessionTeam.trim();
    var cliTeamName = '';
    var resolvedMembers = const <SessionMemberBinding>[];
    var sessionTargets = const <String, String>{};

    if (trimmedTeam.isNotEmpty) {
      final plan = buildTeamSessionMemberPlan(
        workspace: workspace,
        teamId: trimmedTeam,
        rosterMembers: rosterMembers,
        memberClis: memberClis,
      );

      if (members != null) {
        final stagedIds = {for (final m in members) m.rosterMemberId};
        final planIds = {for (final m in plan.members) m.rosterMemberId};
        if (stagedIds.length != members.length ||
            !setEquals(stagedIds, planIds)) {
          throw StateError(
            'staged members disagree with placement: '
            'staged=$stagedIds plan=$planIds',
          );
        }
        resolvedMembers = List<SessionMemberBinding>.unmodifiable(members);
        // Prefer staged targets only when keys match plan inclusion; otherwise
        // fall back to plan (unlike member id mismatch, which is a hard error).
        if (memberTargets != null &&
            setEquals(memberTargets.keys.toSet(), planIds)) {
          sessionTargets = Map<String, String>.unmodifiable(memberTargets);
        } else {
          sessionTargets = plan.memberTargets;
        }
      } else {
        resolvedMembers = stampMemberAcp(
          executionCapabilities: _registry.executionCapabilities,
          members: plan.members,
          memberTargets: plan.memberTargets,
          acpSeed: memberAcpSeed,
          acpPermission: acpPermission,
        );
        sessionTargets = plan.memberTargets;
      }

      if (plan.persistTargets) {
        await updateWorkspaceMemberTargets(
          workspaceId,
          trimmedTeam,
          targets: plan.memberTargets,
        );
        workspace =
            await _readManifest(fs, workspaceId) ??
            workspace.copyWith(
              memberTargetsByTeam: {
                ...workspace.memberTargetsByTeam,
                trimmedTeam: plan.memberTargets,
              },
            );
      }

      final counterCtx = await _counterContext();
      final counter = SessionTeamCounter(
        fs: counterCtx.fs,
        layout: counterCtx.layout,
        locks: _storage.locks.pool('session-team-counters'),
      );
      cliTeamName = await counter.nextCliTeamName(trimmedTeam);
      mark('team-plan');
    }

    final pinnedId = fixedSessionId?.trim() ?? '';
    final sessionId = pinnedId.isNotEmpty ? pinnedId : const Uuid().v4();
    final now = DateTime.now().millisecondsSinceEpoch;
    final resolvedExpertKey = expertKey?.trim() ?? '';
    final resolvedWorkflowId = purpose == SessionPurpose.teamGeneration
        ? (workflowId.trim().isEmpty ||
                  !isValidTeamGenerationWorkflowId(workflowId.trim())
              ? throw ArgumentError.value(
                  workflowId,
                  'workflowId',
                  'teamGeneration sessions require a valid workflow id',
                )
              : workflowId.trim())
        : '';
    // Personal-only by contract: team ACP is stamped per member seat
    // (`SessionMemberBinding.isAcp` / `isAcpChatSeat`), so a team session keeps
    // `acp: false` no matter what the caller requests.
    final sessionFolders = Workspace.foldersForPrimaryPath(
      workspace.folders,
      workingDirectory ?? '',
      usesPosixPaths: _storage.usesPosixPaths,
      defaultTargetId: _lifecycleService == null
          ? null
          : WorkTargetCanonicalizer.defaultFolderTargetId(
              _lifecycleService.currentHome,
            ),
    );
    final primaryTargetId = sessionFolders.isEmpty
        ? WorkspaceFolder.localTargetId
        : sessionFolders.first.targetId;
    final resolvedAcp =
        trimmedTeam.isEmpty &&
        resolveAcpOnTarget(
          executionCapabilities: _registry.executionCapabilities,
          cli: cli,
          targetId: primaryTargetId,
          requested: acp,
        );
    final session = AppSession(
      sessionId: sessionId,
      workspaceId: workspaceId,
      folders: sessionFolders,
      display: '',
      sessionTeam: sessionTeam,
      profileId: '',
      cliTeamName: cliTeamName,
      cli: trimmedTeam.isEmpty ? cli : null,
      provider: trimmedTeam.isEmpty ? (provider?.trim() ?? '') : '',
      model: trimmedTeam.isEmpty ? (model?.trim() ?? '') : '',
      effort: trimmedTeam.isEmpty ? (effort?.trim() ?? '') : '',
      acpMode: trimmedTeam.isEmpty ? (acpMode?.trim() ?? '') : '',
      acpConfig: trimmedTeam.isEmpty ? acpConfig : const {},
      presetId: trimmedTeam.isEmpty ? (presetId?.trim() ?? '') : '',
      members: resolvedMembers,
      memberTargets: sessionTargets,
      launchState: AppSessionLaunchState.created,
      createdAt: now,
      updatedAt: now,
      expertKey: resolvedExpertKey,
      continueOverrides: continueOverrides ?? const SessionContinueOverrides(),
      purpose: purpose,
      workflowId: resolvedWorkflowId,
      protocol: resolvedAcp ? AgentProtocol.acp : AgentProtocol.tui,
      acpPermission: resolvedAcp
          ? acpPermission
          : LaunchSecurityPolicy.fullAccess,
    );
    await fs.ensureSessionDir(workspaceId, sessionId);
    mark('ensure-dir');
    await _writeSession(fs, session);
    mark('write-session');
    appLogger.d(
      '[session-launch] createSession done '
      'session=$sessionId ms=${total.elapsedMilliseconds}',
    );
    // The manifest read above predates the session write, so stamp the new
    // sessionId (newest first, createdAt desc) for the index mirror. The
    // returned workspace keeps its pre-session sessionIds — callers append
    // the new id themselves. Base the mirror on the cached index entry when
    // present: its order is createdAt desc, whereas a fresh indexOnly read
    // returns raw session-directory order (filesystem dependent).
    Workspace? cachedWorkspace;
    for (final w in _workspaceIndexCache.snapshot ?? const <Workspace>[]) {
      if (w.workspaceId == workspaceId) {
        cachedWorkspace = w;
        break;
      }
    }
    final baseIds = cachedWorkspace?.sessionIds ?? workspace.sessionIds;
    await _rememberWorkspace(
      baseIds.contains(sessionId)
          ? workspace
          : workspace.copyWith(sessionIds: [sessionId, ...baseIds]),
    );
    return (session: session, workspace: workspace);
  }

  /// Parses a session document at the load boundary, where the capability
  /// registry is available. An ACP-only CLI forced onto ACP on this target
  /// cannot legitimately be `tui`, so a legacy document (missing both
  /// `protocol` and `acp`) or one a pre-fix build rewrote as `tui` is
  /// re-resolved to ACP here. The check is target-aware, so an ACP-only CLI
  /// on a target without ACP (e.g. WSL) correctly stays PTY. The pure
  /// [AppSession] model stays capability-free.
  AppSession _parseSession(Map<String, Object?> json) {
    final session = AppSession.fromJson(json);
    if (!session.isSimple || session.protocol != AgentProtocol.tui) {
      return session;
    }
    final targetId = session.folders.isEmpty
        ? WorkspaceFolder.localTargetId
        : session.folders.first.targetId;
    final availability = acpAvailabilityFor(
      executionCapabilities: _registry.executionCapabilities,
      cli: session.cli,
      targetId: targetId,
    );
    return availability == AcpAvailability.forced
        ? session.copyWith(protocol: AgentProtocol.acp)
        : session;
  }

  Future<AppSession?> _readSession(
    SessionRepositoryFs fs,
    String workspaceId,
    String sessionId,
  ) async {
    final raw = await fs.readText(fs.sessionFile(workspaceId, sessionId));
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is Map<String, Object?>) {
        return _parseSession(json);
      }
    } on Object catch (error) {
      if (isStorageTransportFailure(error)) rethrow;
      return null;
    }
    return null;
  }

  Future<AppSession?> findById(String sessionId) async {
    final fs = await _fs();
    return _findSession(fs, sessionId);
  }

  Future<AppSession?> _findSession(
    SessionRepositoryFs fs,
    String sessionId, {
    String? workspaceId,
  }) async {
    final hinted = workspaceId?.trim() ?? '';
    if (hinted.isNotEmpty) {
      final session = await _readSession(fs, hinted, sessionId);
      if (session != null) return session;
    }

    // Manifest listing is not the only source of workspace ids: apply-plan
    // overlays can drop `manifest.json` while session.json remains, and the
    // durable workspaces-index plus in-memory cache still know the id.
    final ids = <String>{
      if (hinted.isNotEmpty) hinted,
      ...await fs.listWorkspaceDirectoryIds(),
      for (final workspace
          in _workspaceIndexCache.snapshot ?? const <Workspace>[])
        workspace.workspaceId,
    };
    final indexed = await WorkspaceIndexStore(fs).tryRead();
    if (indexed != null) {
      for (final workspace in indexed) {
        ids.add(workspace.workspaceId);
      }
    }
    for (final id in ids) {
      if (id == hinted) continue;
      final session = await _readSession(fs, id, sessionId);
      if (session != null) return session;
    }
    return null;
  }

  Future<void> _writeSession(SessionRepositoryFs fs, AppSession session) async {
    final workspaceId = session.workspaceId.trim();
    if (workspaceId.isEmpty) {
      throw StateError('Session ${session.sessionId} missing workspaceId');
    }
    await fs.writeText(
      fs.sessionFile(workspaceId, session.sessionId),
      jsonEncode(session.toJson()),
    );
    await _trySyncSessionListIndex(fs, workspaceId, (store) {
      return store.upsert(SessionListEntry.fromSession(session));
    });
  }

  /// Derived `sessions-index.json` must not fail source-of-truth mutations.
  /// The next list load rebuilds when ids mismatch.
  Future<void> _trySyncSessionListIndex(
    SessionRepositoryFs fs,
    String workspaceId,
    Future<void> Function(SessionListIndexStore store) mutate,
  ) async {
    try {
      await mutate(SessionListIndexStore(fs, workspaceId));
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[session-list-index] derived write failed workspace=$workspaceId',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> markSessionLaunched(String sessionId) {
    return markSessionStarted(sessionId);
  }

  Future<SessionMemberBinding> ensureMemberBinding(
    String sessionId,
    String rosterMemberId, {
    required AgentId cli,
    String? typeId,
    String? workspaceId,
  }) {
    return _withSessionFile(sessionId, () async {
      final fs = await _fs();
      final existing = await _findSession(
        fs,
        sessionId,
        workspaceId: workspaceId,
      );
      if (existing == null) {
        throw StateError('Unknown sessionId: $sessionId');
      }
      final trimmedMemberId = rosterMemberId.trim();
      if (trimmedMemberId.isEmpty) {
        throw ArgumentError.value(
          rosterMemberId,
          'rosterMemberId',
          'must not be empty',
        );
      }
      final found = existing.bindingFor(trimmedMemberId);
      if (found != null) return found;

      final now = DateTime.now().millisecondsSinceEpoch;
      final binding = SessionMemberBinding(
        rosterMemberId: trimmedMemberId,
        typeId: (typeId ?? trimmedMemberId).trim(),
        taskId: const Uuid().v4(),
        cli: cli,
      );
      await _writeSession(
        fs,
        existing.copyWith(
          members: [...existing.members, binding],
          updatedAt: now,
        ),
      );
      return binding;
    });
  }

  /// Records a CLI-native resume id for [sessionId]. Team sessions store it on
  /// the matching member binding ([rosterMemberId]); personal sessions store it
  /// at the session level. No-op when already equal. See
  /// `docs/session-resume-architecture.md`.
  Future<void> recordNativeSessionId(
    String sessionId, {
    required String tool,
    required String nativeId,
    String? rosterMemberId,
  }) {
    final trimmedTool = tool.trim();
    final trimmedId = nativeId.trim();
    if (trimmedTool.isEmpty || trimmedId.isEmpty) return Future.value();
    return _withSessionFile(sessionId, () async {
      final fs = await _fs();
      final existing = await _findSession(fs, sessionId);
      if (existing == null) return;
      final memberId = rosterMemberId?.trim() ?? '';
      AppSession updated;
      if (memberId.isNotEmpty) {
        final binding = existing.bindingFor(memberId);
        if (binding == null) return;
        final next = binding.withNativeSessionId(trimmedTool, trimmedId);
        if (identical(next, binding)) return;
        updated = existing.copyWith(
          members: [
            for (final m in existing.members)
              if (m.rosterMemberId == memberId) next else m,
          ],
        );
      } else {
        final next = existing.withNativeSessionId(trimmedTool, trimmedId);
        if (identical(next, existing)) return;
        updated = next;
      }
      await _writeSession(
        fs,
        updated.copyWith(updatedAt: DateTime.now().millisecondsSinceEpoch),
      );
    });
  }

  Future<void> markSessionStarted(String sessionId) {
    return _withSessionFile(sessionId, () async {
      final fs = await _fs();
      final existing = await _findSession(fs, sessionId);
      if (existing == null) return;
      if (existing.launchState == AppSessionLaunchState.started) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      await _writeSession(
        fs,
        existing.copyWith(
          launchState: AppSessionLaunchState.started,
          updatedAt: now,
        ),
      );
    });
  }

  Future<void> renameSession(String sessionId, String newName) {
    return _withSessionFile(sessionId, () async {
      final fs = await _fs();
      final existing = await _findSession(fs, sessionId);
      if (existing == null) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      await _writeSession(
        fs,
        existing.copyWith(display: newName, updatedAt: now),
      );
    });
  }

  Future<AppSession?> touchSession(String sessionId) {
    return _withSessionFile(sessionId, () async {
      final fs = await _fs();
      final existing = await _findSession(fs, sessionId);
      if (existing == null) return null;
      final now = DateTime.now().millisecondsSinceEpoch;
      final updated = existing.copyWith(updatedAt: now);
      await _writeSession(fs, updated);
      return updated;
    });
  }

  Future<AppSession?> toggleSessionPin(String sessionId) {
    return _withSessionFile(sessionId, () async {
      final fs = await _fs();
      final existing = await _findSession(fs, sessionId);
      if (existing == null) return null;
      final now = DateTime.now().millisecondsSinceEpoch;
      final updated = existing.copyWith(
        pinned: !existing.pinned,
        updatedAt: now,
      );
      await _writeSession(fs, updated);
      return updated;
    });
  }

  /// Persists ACP compose permission for a personal session or mixed ACP seat.
  ///
  /// Personal writes [AppSession.acpPermission] when [AppSession.isAcp] is true.
  /// Mixed writes the named binding when that binding is ACP. PTY personal,
  /// missing/non-ACP bindings, and unknown sessions are no-ops.
  Future<AppSession?> updateAcpPermission(
    String sessionId, {
    String? memberId,
    required LaunchSecurityPolicy policy,
  }) {
    return _withSessionFile(sessionId, () async {
      final fs = await _fs();
      final existing = await _findSession(fs, sessionId);
      if (existing == null) return null;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (existing.isAcp) {
        if (existing.acpPermission == policy) return existing;
        final updated = existing.copyWith(
          acpPermission: policy,
          updatedAt: now,
        );
        await _writeSession(fs, updated);
        return updated;
      }
      final id = memberId?.trim() ?? '';
      if (id.isEmpty) return existing;
      final binding = existing.bindingFor(id);
      if (binding == null || !binding.isAcp) return existing;
      if (binding.acpPermission == policy) return existing;
      final updatedBinding = SessionMemberBinding(
        rosterMemberId: binding.rosterMemberId,
        taskId: binding.taskId,
        typeId: binding.typeId,
        cli: binding.cli,
        nativeSessionIds: binding.nativeSessionIds,
        protocol: binding.protocol,
        acpPermission: policy,
      );
      final updated = existing.copyWith(
        members: [
          for (final member in existing.members)
            if (member.rosterMemberId == id) updatedBinding else member,
        ],
        updatedAt: now,
      );
      await _writeSession(fs, updated);
      return updated;
    });
  }

  Future<AppSession?> setSessionArchived(String sessionId, bool archived) {
    return _withSessionFile(sessionId, () async {
      final fs = await _fs();
      final existing = await _findSession(fs, sessionId);
      if (existing == null) return null;
      if (existing.archived == archived) return existing;
      final now = DateTime.now().millisecondsSinceEpoch;
      final updated = existing.copyWith(archived: archived, updatedAt: now);
      await _writeSession(fs, updated);
      return updated;
    });
  }

  Future<void> updateSessionTeam(String sessionId, String sessionTeam) {
    return _withSessionFile(sessionId, () async {
      final fs = await _fs();
      final existing = await _findSession(fs, sessionId);
      if (existing == null) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      await _writeSession(
        fs,
        existing.copyWith(sessionTeam: sessionTeam, updatedAt: now),
      );
    });
  }

  Future<void> updateContinueOverrides(
    String sessionId,
    SessionContinueOverrides overrides,
  ) {
    return _withSessionFile(sessionId, () async {
      final fs = await _fs();
      final existing = await _findSession(fs, sessionId);
      if (existing == null) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      await _writeSession(
        fs,
        existing.copyWith(continueOverrides: overrides, updatedAt: now),
      );
    });
  }

  /// Persists the live ACP selection for the personal seat ([memberId] null)
  /// or one team member binding.
  ///
  /// Returns the written row, or null when the session file is gone (scratch
  /// `local-` sessions have no row yet). An unchanged row is not rewritten.
  ///
  /// `updatedAt` is deliberately left alone: restoring a seat's selection (or
  /// self-healing an old row with the package default) must not reorder the
  /// conversation list as if a turn had run.
  Future<AppSession?> updateAcpSelection(
    String sessionId,
    AcpSessionSelection selection, {
    String? memberId,
  }) {
    return _withSessionFile(sessionId, () async {
      final fs = await _fs();
      final existing = await _findSession(fs, sessionId);
      if (existing == null) return null;
      final patched = existing.withAcpSelection(selection, memberId: memberId);
      if (identical(patched, existing)) return existing;
      await _writeSession(fs, patched);
      return patched;
    });
  }

  /// Patches Simple-launch identity fields without touching [AppSession.continueOverrides].
  Future<void> updateSimpleLaunchIdentity(
    String sessionId, {
    String? presetId,
    String? provider,
    String? model,
    String? effort,
  }) {
    return _withSessionFile(sessionId, () async {
      final fs = await _fs();
      final existing = await _findSession(fs, sessionId);
      if (existing == null) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      await _writeSession(
        fs,
        existing.copyWith(
          presetId: presetId != null ? presetId.trim() : existing.presetId,
          provider: provider != null ? provider.trim() : existing.provider,
          model: model != null ? model.trim() : existing.model,
          effort: effort != null ? effort.trim() : existing.effort,
          updatedAt: now,
        ),
      );
    });
  }

  /// Persists a manual arrangement: stamps each session's [AppSession.sortOrder]
  /// to its position in [orderedSessionIds] (1-based, so untouched sessions at
  /// the default `0` keep sorting first). Sessions absent from disk are skipped.
  Future<void> reorderSessions(List<String> orderedSessionIds) async {
    for (var i = 0; i < orderedSessionIds.length; i++) {
      final sessionId = orderedSessionIds[i];
      final order = i + 1;
      await _withSessionFile(sessionId, () async {
        final fs = await _fs();
        final existing = await _findSession(fs, sessionId);
        if (existing == null || existing.sortOrder == order) return;
        await _writeSession(fs, existing.copyWith(sortOrder: order));
      });
    }
  }

  Future<void> clearAllSessionTeams() async {
    final fs = await _fs();
    for (final json in await fs.listAllSessionJsonMaps()) {
      try {
        final session = _parseSession(json);
        await _withSessionFile(session.sessionId, () async {
          final innerFs = await _fs();
          final fresh = await _findSession(innerFs, session.sessionId);
          if (fresh == null) return;
          await _writeSession(
            innerFs,
            fresh.copyWith(
              sessionTeam: '',
              cliTeamName: '',
              members: const [],
              updatedAt: DateTime.now().millisecondsSinceEpoch,
            ),
          );
        });
      } on Object {
        continue;
      }
    }
  }

  Future<void> deleteSession(String sessionId) async {
    await _withSessionFile(sessionId, () async {
      final fs = await _fs();
      final existing = await _findSession(fs, sessionId);
      if (existing == null) return;
      final workspaceId = existing.workspaceId.trim();
      final teamId = existing.sessionTeam.trim();
      if (teamId.isNotEmpty) {
        await _lifecycleService?.destroyCliState(
          workspaceId: workspaceId,
          teamId: teamId,
          sessionId: sessionId,
          session: existing,
        );
      } else if (workspaceId.isNotEmpty) {
        await _lifecycleService?.destroyStandaloneCliState(
          workspaceId: workspaceId,
          sessionId: sessionId,
          session: existing,
        );
      }
      await fs.deleteSessionDir(workspaceId, sessionId);
      await _trySyncSessionListIndex(fs, workspaceId, (store) {
        return store.remove(sessionId);
      });
      final workspace = await _readManifest(fs, workspaceId);
      if (workspace != null) {
        await _writeManifest(
          fs,
          workspace.copyWith(updatedAt: DateTime.now().millisecondsSinceEpoch),
        );
        // Mirror the sessionIds change into the index snapshot. The in-memory
        // cache may be cold on a fresh repository instance; the manifest read
        // above already lists the surviving session directories, so use it as
        // the base instead of skipping the mirror.
        Workspace? cached;
        for (final w in _workspaceIndexCache.snapshot ?? const <Workspace>[]) {
          if (w.workspaceId == workspaceId) {
            cached = w;
            break;
          }
        }
        final base = cached ?? workspace;
        await _rememberWorkspace(
          base.copyWith(
            sessionIds: [
              for (final id in base.sessionIds)
                if (id != sessionId) id,
            ],
          ),
        );
      }
    });
  }

  /// Duplicates a Simple session together with its CLI runtime state
  /// (conversation-history fork). See
  /// `docs/superpowers/specs/2026-08-26-duplicate-session-design.md`.
  ///
  /// Copies `runtime/{tool}/` verbatim and seeds the fork's
  /// [AppSession.nativeSessionIds] so resume/history resolve against the
  /// copied state: postCaptured CLIs reuse their persisted entry,
  /// clientPinned CLIs get the source sessionId (the pinned transcript
  /// filename). Team sessions are rejected. On a mid-copy failure (tree copy
  /// or first fork-record write) the half-written target directory is removed
  /// before rethrowing.
  Future<AppSession> duplicateSession(
    String sourceSessionId, {
    required String display,
  }) {
    return _withSessionFile(sourceSessionId, () async {
      final fs = await _fs();
      final source = await _findSession(fs, sourceSessionId);
      if (source == null) {
        throw StateError('Unknown sessionId: $sourceSessionId');
      }
      if (!source.isSimple) {
        throw StateError(
          'duplicateSession supports Simple sessions only '
          '(source ${source.sessionId} is teamed)',
        );
      }
      final cli = source.cli ?? kDefaultAgentId;
      final tool = cli.value;
      final now = DateTime.now().millisecondsSinceEpoch;
      final newSessionId = const Uuid().v4();

      final persisted = source.nativeSessionIds[tool]?.trim() ?? '';
      final pinsOwnTranscript =
          _registry.capability<AiHistoryCapability>(cli)?.binding ==
          ResumeBinding.clientPinned;
      final seededNativeId = persisted.isNotEmpty
          ? persisted
          : pinsOwnTranscript
          ? source.sessionId
          : '';

      var fork = AppSession(
        sessionId: newSessionId,
        workspaceId: source.workspaceId,
        folders: List.of(source.folders),
        memberTargets: Map.of(source.memberTargets),
        display: display,
        cli: cli,
        provider: source.provider,
        model: source.model,
        effort: source.effort,
        presetId: source.presetId,
        nativeSessionIds: seededNativeId.isEmpty
            ? const {}
            : {tool: seededNativeId},
        launchState: AppSessionLaunchState.created,
        createdAt: now,
        updatedAt: now,
        expertKey: source.expertKey,
        continueOverrides: source.continueOverrides,
        protocol: source.protocol,
        acpPermission: source.acpPermission,
      );
      try {
        await fs.ensureSessionDir(source.workspaceId, newSessionId);
        final sourceToolDir = fs.layout.sessionRuntimeToolDir(
          source.workspaceId,
          sourceSessionId,
          tool,
        );
        if ((await fs.fs.stat(sourceToolDir)).isDirectory) {
          await fs.fs.copyTree(
            source: sourceToolDir,
            destination: fs.layout.sessionRuntimeToolDir(
              source.workspaceId,
              newSessionId,
              tool,
            ),
          );
        }
        await _writeSession(fs, fork);
      } on Object {
        await fs.deleteSessionDir(source.workspaceId, newSessionId);
        rethrow;
      }

      // Index mirror — same prepend semantics as createSession.
      Workspace? cachedWorkspace;
      for (final w in _workspaceIndexCache.snapshot ?? const <Workspace>[]) {
        if (w.workspaceId == source.workspaceId) {
          cachedWorkspace = w;
          break;
        }
      }
      final manifest = await _readManifest(
        fs,
        source.workspaceId,
        indexOnly: true,
      );
      final indexEntry = cachedWorkspace ?? manifest;
      if (indexEntry == null) {
        // The manifest read raced an external workspace delete; the fork
        // record itself is already persisted. Skip the mirror (the index
        // rebuilds from disk on next boot) instead of crashing the duplicate.
        appLogger.w(
          '[session-duplicate] workspace ${source.workspaceId} missing from '
          'index snapshot and manifest; skipped session-index mirror for '
          '$newSessionId',
        );
      } else {
        final baseIds = indexEntry.sessionIds;
        if (!baseIds.contains(newSessionId)) {
          await _rememberWorkspace(
            indexEntry.copyWith(sessionIds: [newSessionId, ...baseIds]),
          );
        }
      }
      appLogger.d(
        '[session-duplicate] duplicated $sourceSessionId -> $newSessionId '
        'tool=$tool',
      );
      return fork;
    });
  }

  Future<({Workspace workspace, List<AppSession> sessions})> cloneWorkspace(
    String sourceWorkspaceId, {
    String? display,
    List<TeamMemberConfig> rosterMembers = const [],
  }) async {
    final fs = await _fs();
    final source = await _readManifest(fs, sourceWorkspaceId);
    if (source == null) {
      throw StateError('Unknown workspaceId: $sourceWorkspaceId');
    }

    final sourceSessions = sessionsForWorkspace(source, await loadSessions());
    final now = DateTime.now().millisecondsSinceEpoch;
    final newWorkspaceId = const Uuid().v4();
    final newWorkspace = Workspace(
      workspaceId: newWorkspaceId,
      folders: List.of(source.folders),
      display: (display ?? source.display).trim(),
      icon: source.icon,
      createdAt: now,
      updatedAt: now,
    );
    await _writeManifest(fs, newWorkspace);

    final clonedSessions = <AppSession>[];
    for (final old in sourceSessions) {
      clonedSessions.add(
        await _cloneSessionRecord(
          fs,
          old,
          newWorkspaceId,
          rosterMembers: rosterMembers,
        ),
      );
    }

    await _rememberWorkspace(
      newWorkspace.copyWith(
        sessionIds: [for (final s in clonedSessions) s.sessionId],
      ),
    );
    return (
      workspace: (await _readManifest(fs, newWorkspaceId)) ?? newWorkspace,
      sessions: clonedSessions,
    );
  }

  Future<AppSession> _cloneSessionRecord(
    SessionRepositoryFs fs,
    AppSession source,
    String targetWorkspaceId, {
    required List<TeamMemberConfig> rosterMembers,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    var cliTeamName = '';
    var members = const <SessionMemberBinding>[];
    final trimmedTeam = source.sessionTeam.trim();
    if (trimmedTeam.isNotEmpty) {
      final valid = rosterMembers.where((m) => m.isValid).toList();
      if (valid.isNotEmpty) {
        final counterCtx = await _counterContext();
        final counter = SessionTeamCounter(
          fs: counterCtx.fs,
          layout: counterCtx.layout,
          locks: _storage.locks.pool('session-team-counters'),
        );
        cliTeamName = await counter.nextCliTeamName(trimmedTeam);
        members = [
          for (final inst in expandTeamRoster(valid))
            SessionMemberBinding(
              rosterMemberId: inst.instanceId,
              typeId: inst.type.id,
              taskId: const Uuid().v4(),
              cli: copyCliFromSourceBinding(
                sourceMembers: source.members,
                rosterMemberId: inst.instanceId,
                typeId: inst.type.id,
              ),
            ),
        ];
      }
    }

    final sessionId = const Uuid().v4();
    final session = AppSession(
      sessionId: sessionId,
      workspaceId: targetWorkspaceId,
      folders: List.of(source.folders),
      display: source.display,
      sessionTeam: source.sessionTeam,
      cliTeamName: cliTeamName,
      members: members,
      launchState: AppSessionLaunchState.created,
      createdAt: now,
      updatedAt: now,
    );
    await fs.ensureSessionDir(targetWorkspaceId, sessionId);
    await _writeSession(fs, session);
    return session;
  }

  Future<void> deleteWorkspace(String workspaceId) async {
    final fs = await _fs();
    final workspace = await _readManifest(fs, workspaceId);
    if (workspace == null) return;

    final sessions = sessionsForWorkspace(workspace, await loadSessions());
    for (final session in sessions) {
      await deleteSession(session.sessionId);
    }

    await WorkspaceIconService(
      storage: WorkspaceIconStorage(filesystem: fs.fs),
    ).deleteAllCustomFilesForWorkspace(
      workspaceDir: fs.workspaceDir(workspaceId),
      workspaceId: workspaceId,
      icon: workspace.icon,
    );

    await fs.deleteWorkspaceDir(workspaceId);
    await _forgetWorkspace(workspaceId);
  }
}
