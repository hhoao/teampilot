import 'dart:convert';

import '../services/io/filesystem.dart';
import '../services/io/local_filesystem.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'session_snapshot_reader.dart';

/// Local or remote file access for [SessionRepository].
///
/// Workspaces live at `workspace/workspaces/{workspaceId}/manifest.json`; each session
/// is `workspace/workspaces/{workspaceId}/sessions/{sessionId}/session.json`.
class SessionRepositoryFs {
  SessionRepositoryFs({
    required this.teampilotRoot,
    required Filesystem fs,
    WorkspaceLayout? layout,
    Iterable<SessionCleanupCapability> cleanupCapabilities = const [],
  }) : fs = fs,
       _cleanupCapabilities = List.unmodifiable(cleanupCapabilities),
       _layout =
           layout ?? WorkspaceLayout(teampilotRoot: teampilotRoot, fs: fs);

  final String teampilotRoot;
  final Filesystem fs;
  final WorkspaceLayout _layout;
  final List<SessionCleanupCapability> _cleanupCapabilities;

  WorkspaceLayout get layout => _layout;

  String get workspacesDir => _layout.workspacesDir;

  String workspaceDir(String workspaceId) => _layout.workspaceDir(workspaceId);

  String manifestFile(String workspaceId) => _layout.manifestFile(workspaceId);

  String sessionsDir(String workspaceId) => _layout.sessionsDir(workspaceId);

  String sessionDir(String workspaceId, String sessionId) =>
      _layout.sessionDir(workspaceId, sessionId);

  String sessionFile(String workspaceId, String sessionId) =>
      _layout.sessionFile(workspaceId, sessionId);

  Future<String?> readText(String path) => fs.readString(path);

  Future<void> writeText(String path, String contents) =>
      fs.atomicWrite(path, contents);

  Future<bool> exists(String path) async => (await fs.stat(path)).exists;

  Future<void> ensureWorkspaceDir(String workspaceId) =>
      fs.ensureDir(workspaceDir(workspaceId));

  Future<void> ensureSessionDir(String workspaceId, String sessionId) =>
      fs.ensureDir(sessionDir(workspaceId, sessionId));

  Future<bool> _cleanup(SessionCleanupContext context) async {
    var safeToDelete = true;
    for (final capability in _cleanupCapabilities) {
      try {
        await capability.cleanup(context);
      } on Object {
        if (capability.preventsTreeDeletionOnFailure) safeToDelete = false;
      }
    }
    return safeToDelete;
  }

  /// Recursively removes one workspace's entire directory.
  Future<void> deleteWorkspaceDir(String workspaceId) async {
    try {
      if (!await _cleanup(
        SessionCleanupContext(
          kind: SessionCleanupKind.workspace,
          fs: fs,
          layout: _layout,
          workspaceId: workspaceId,
        ),
      )) {
        return;
      }
      await fs.removeRecursive(workspaceDir(workspaceId));
    } on Object {
      // best effort
    }
  }

  /// Recursively removes one session's entire directory (metadata + bus + runtime).
  Future<void> deleteSessionDir(String workspaceId, String sessionId) async {
    try {
      if (!await _cleanup(
        SessionCleanupContext(
          kind: SessionCleanupKind.session,
          fs: fs,
          layout: _layout,
          workspaceId: workspaceId,
          sessionId: sessionId,
        ),
      )) {
        return;
      }
      await fs.removeRecursive(sessionDir(workspaceId, sessionId));
    } on Object {
      // best effort
    }
  }

  /// Workspace directories on disk, including those whose `manifest.json` was
  /// dropped. Session lookup must not require the listing filter used by
  /// workspace-index rebuilds.
  Future<List<String>> listWorkspaceDirectoryIds() async {
    final stat = await fs.stat(workspacesDir);
    if (!stat.isDirectory) return const [];
    return [
      for (final entry in await fs.listDir(workspacesDir))
        if (entry.isDirectory) entry.name,
    ];
  }

  Future<List<String>> listWorkspaceIds() async {
    final ids = await Future.wait(
      (await listWorkspaceDirectoryIds()).map((id) async {
        if ((await fs.stat(manifestFile(id))).exists) return id;
        return null;
      }),
    );
    return [
      for (final id in ids)
        if (id != null) id,
    ];
  }

  /// Caps concurrent `session.json` reads so a workspace with many sessions
  /// does not open one SFTP request per session at once (which can stall the
  /// single SSH channel). 16 keeps local disk and remote SFTP both busy.
  static const int _sessionReadConcurrency = 16;

  Future<List<Map<String, Object?>>> listSessionJsonMapsForWorkspace(
    String workspaceId,
  ) async {
    final dir = sessionsDir(workspaceId);
    // Native: local disk walk + decode. SFTP/WSL hold non-sendable handles, so
    // they fall through to the async path below.
    if (fs is LocalFilesystem) {
      try {
        return await SessionSnapshotReader.readSessionMaps(dir);
      } on Object {
        // Fall back to the filesystem abstraction below.
      }
    }
    final stat = await fs.stat(dir);
    if (!stat.isDirectory) return const [];
    final sessionIds = [
      for (final entry in await fs.listDir(dir))
        if (entry.isDirectory) entry.name,
    ];
    if (sessionIds.isEmpty) return const [];

    // Read sessions concurrently (bounded) instead of serially. On SSH this
    // turns N round-trips-in-sequence into N/concurrency batches; on local
    // disk it overlaps the read+decode work. Order is not preserved — callers
    // sort by updatedAt/createdAt anyway.
    final maps = <Map<String, Object?>>[];
    for (var i = 0; i < sessionIds.length; i += _sessionReadConcurrency) {
      final batch = sessionIds.skip(i).take(_sessionReadConcurrency);
      final decoded = await Future.wait(
        batch.map((id) => _readSessionJsonMap(workspaceId, id)),
      );
      for (final map in decoded) {
        if (map != null) maps.add(map);
      }
    }
    return maps;
  }

  Future<Map<String, Object?>?> _readSessionJsonMap(
    String workspaceId,
    String sessionId,
  ) async {
    try {
      final text = await fs.readString(sessionFile(workspaceId, sessionId));
      if (text == null || text.isEmpty) return null;
      final decoded = jsonDecode(text);
      if (decoded is Map) return Map<String, Object?>.from(decoded);
    } on Object {
      // Skip unreadable/corrupt session files; best-effort listing.
    }
    return null;
  }

  Future<List<Map<String, Object?>>> listAllSessionJsonMaps() async {
    final maps = <Map<String, Object?>>[];
    for (final workspaceId in await listWorkspaceIds()) {
      maps.addAll(await listSessionJsonMapsForWorkspace(workspaceId));
    }
    return maps;
  }

  Future<List<String>> listSessionDirectoryIds(String workspaceId) async {
    final dir = sessionsDir(workspaceId);
    final stat = await fs.stat(dir);
    if (!stat.isDirectory) return const [];
    return [
      for (final entry in await fs.listDir(dir))
        if (entry.isDirectory) entry.name,
    ];
  }

  Future<List<String>> listSessionIdsForWorkspace(String workspaceId) async {
    final dir = sessionsDir(workspaceId);
    // Native: one sync walk + decode, same fast path as
    // [listSessionJsonMapsForWorkspace]. The serial async stat+read per
    // session below costs an event-loop turnaround per await, which on a busy
    // UI isolate (rendering terminals, debug builds) multiplies into seconds
    // for workspaces with hundreds of sessions; sync ops sidestep that.
    if (fs is LocalFilesystem) {
      try {
        final dated = <({String id, int createdAt})>[];
        for (final map in SessionSnapshotReader.readSessionMapsSync(dir)) {
          final id = map['sessionId'] as String?;
          if (id == null || id.isEmpty) continue;
          final createdAt = map['createdAt'] as int? ?? 0;
          dated.add((id: id, createdAt: createdAt));
        }
        dated.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return [for (final e in dated) e.id];
      } on Object {
        // Fall back to the filesystem abstraction below.
      }
    }
    final stat = await fs.stat(dir);
    if (!stat.isDirectory) return const [];
    final ids = [
      for (final entry in await fs.listDir(dir))
        if (entry.isDirectory) entry.name,
    ];
    if (ids.isEmpty) return const [];

    // Remote planes (SFTP/WSL) pay a round-trip per operation, so the previous
    // serial stat+read loop turned into hundreds of round-trips for a workspace
    // with many sessions (230s for 1.3k sessions over a 10ms link). Read with
    // the same bounded concurrency as [listSessionJsonMapsForWorkspace]; the
    // stat is dropped because a missing `session.json` already reads as null.
    final dated = <({String id, int createdAt})>[];
    for (var i = 0; i < ids.length; i += _sessionReadConcurrency) {
      final batch = ids.skip(i).take(_sessionReadConcurrency);
      final read = await Future.wait([
        for (final id in batch) _readSessionCreatedAt(workspaceId, id),
      ]);
      dated.addAll(read.whereType<({String id, int createdAt})>());
    }
    // Stable createdAt-desc: equal timestamps keep directory order.
    final ordered =
        [for (var i = 0; i < dated.length; i++) (entry: dated[i], index: i)]
          ..sort((a, b) {
            final byCreated = b.entry.createdAt.compareTo(a.entry.createdAt);
            return byCreated != 0 ? byCreated : a.index.compareTo(b.index);
          });
    return [for (final e in ordered) e.entry.id];
  }

  /// `createdAt` of one session document, or `null` when it is missing.
  Future<({String id, int createdAt})?> _readSessionCreatedAt(
    String workspaceId,
    String sessionId,
  ) async {
    try {
      final text = await fs.readString(sessionFile(workspaceId, sessionId));
      if (text == null || text.isEmpty) return null;
      final decoded = jsonDecode(text);
      if (decoded is! Map) return (id: sessionId, createdAt: 0);
      return (id: sessionId, createdAt: decoded['createdAt'] as int? ?? 0);
    } on Object {
      // best effort — keep the id, fall back to directory order
      return (id: sessionId, createdAt: 0);
    }
  }
}
