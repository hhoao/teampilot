import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import 'lock_pool.dart';
import 'workspace_cli_cache.dart';
import 'workspace_layout.dart';

import 'lock_pool.dart';

/// Tools with a `cli-defaults/{tool}/` tree (see [RuntimeLayout]).
///
/// The host installs the registered agent ids at startup (`AppAgentRegistry`);
/// api itself cannot import the app registry, and a hard-coded list would drift.
List<String> runtimeLayoutDefaultTools = const [];

/// Canonical paths for CLI **runtime config** under TeamPilot app data.
///
/// See [docs/workspace-storage-layout.md] for the full tree. [WorkspaceLayout]
/// owns UI metadata; this class owns `cli-defaults/`, `identities-runtime/`, and
/// session/runtime inheritance under each workspace session.
class RuntimeLayout implements SessionRuntimePaths {
  RuntimeLayout({
    required this.teampilotRoot,
    required AgentWritableFileSystem fs,
    WorkspaceLayout? workspace,
  }) : _fs = fs,
       workspace =
           workspace ?? WorkspaceLayout(teampilotRoot: teampilotRoot, fs: fs);

  final String teampilotRoot;
  final AgentWritableFileSystem _fs;
  final WorkspaceLayout workspace;

  static final _identityInheritLocks = LockPool();
  static final _workspaceInheritLocks = LockPool();

  p.Context get pathContext => _fs.pathContext;

  p.Context get _pathContext => pathContext;

  String get cliDefaultsDir => _pathContext.join(teampilotRoot, 'cli-defaults');

  String get identitiesRuntimeDir =>
      _pathContext.join(teampilotRoot, 'identities-runtime');

  String appToolRoot(String tool) =>
      _pathContext.join(cliDefaultsDir, tool.trim());

  String identityRuntimeDir(String profileId) =>
      _pathContext.join(identitiesRuntimeDir, profileId.trim());

  String identityToolDir(String profileId, String tool) =>
      _pathContext.join(identityRuntimeDir(profileId), tool.trim());

  String identitySessionCounterFile(String profileId) =>
      _pathContext.join(identityRuntimeDir(profileId), 'session-counter.json');

  String identityMcpDir(String profileId) =>
      _pathContext.join(identityRuntimeDir(profileId), 'mcp');

  String identityMcpServersFile(String profileId) =>
      _pathContext.join(identityMcpDir(profileId), 'servers.json');

  String workspaceConfigToolDir(String workspaceId, String tool) =>
      workspace.workspaceConfigToolDir(workspaceId, tool);

  String sessionRuntimeToolDir(
    String workspaceId,
    String sessionId,
    String tool, {
    String? memberId,
  }) => workspace.sessionRuntimeToolDir(
    workspaceId,
    sessionId,
    tool,
    memberId: memberId,
  );

  String sessionRuntimePluginsDir(
    String workspaceId,
    String sessionId,
    String tool, {
    String? memberId,
  }) => workspace.sessionRuntimePluginsDir(
    workspaceId,
    sessionId,
    tool,
    memberId: memberId,
  );

  String sessionRuntimePluginPoolDir(
    String workspaceId,
    String sessionId,
    String tool, {
    String? memberId,
  }) => workspace.sessionRuntimePluginPoolDir(
    workspaceId,
    sessionId,
    tool,
    memberId: memberId,
  );

  String workspaceTeamRuntimeDir(String workspaceId, String teamId) =>
      workspace.workspaceTeamRuntimeDir(workspaceId, teamId);

  String workspaceRuntimeToolDir(
    String workspaceId,
    String teamId,
    String tool,
  ) => workspace.workspaceRuntimeToolDir(workspaceId, teamId, tool);

  String workspaceLifecycleManifestPath(
    String workspaceId,
    String teamId,
    String tool,
  ) => workspace.workspaceLifecycleManifestPath(workspaceId, teamId, tool);

  String workspaceRuntimeMemberToolDir(
    String workspaceId,
    String teamId,
    String memberId,
    String tool,
  ) => workspace.workspaceRuntimeMemberToolDir(
    workspaceId,
    teamId,
    memberId,
    tool,
  );

  String get appFlashskyaiLlmConfigFile =>
      _pathContext.join(appToolRoot('flashskyai'), 'llm_config.json');

  List<String> transcriptSearchRoots({
    required String workspaceId,
    required String sessionId,
    String? profileId,
    String? memberId,
    Iterable<String>? tools,
  }) {
    final trimmedIdentity = profileId?.trim() ?? '';
    final trimmedWorkspace = workspaceId.trim();
    final trimmedSession = sessionId.trim();
    final trimmedMember = memberId?.trim() ?? '';
    final tt = (tools ?? runtimeLayoutDefaultTools)
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    return [
      for (final tool in tt) appToolRoot(tool),
      if (trimmedIdentity.isNotEmpty)
        for (final tool in tt) identityToolDir(trimmedIdentity, tool),
      if (trimmedWorkspace.isNotEmpty)
        for (final tool in tt) workspaceConfigToolDir(trimmedWorkspace, tool),
      if (trimmedWorkspace.isNotEmpty && trimmedSession.isNotEmpty)
        for (final tool in tt) ...[
          // Mixed seats nest under runtime/<member>/<tool>. Native Claude /
          // flashskyai agent teams share runtime/<tool> (no member segment) so
          // History must search both when a memberId is present.
          if (trimmedMember.isNotEmpty)
            sessionRuntimeToolDir(
              trimmedWorkspace,
              trimmedSession,
              tool,
              memberId: trimmedMember,
            ),
          sessionRuntimeToolDir(trimmedWorkspace, trimmedSession, tool),
        ],
    ];
  }

  static String workspaceBucketForPrimaryPath(String primaryPath) {
    var s = primaryPath.trim().replaceAll('\\', '/');
    if (s.isEmpty) return '';
    final wslStyle = windowsPathToWsl(s);
    if (wslStyle != null) {
      s = wslStyle;
    } else if (!s.startsWith('/')) {
      s = p.normalize(s).replaceAll('\\', '/');
    }
    if (s == '.' || s == '/') return '';
    return s.replaceAll('/', '-');
  }

  Future<void> ensureAppToolLayout(String tool) async {
    await _fs.ensureDir(appToolRoot(tool));
  }

  static String _identityInheritLockKey(String profileId, String tool) =>
      '${profileId.trim()}|${tool.trim()}';

  static String _workspaceInheritLockKey(String workspaceId, String tool) =>
      'workspace|${workspaceId.trim()}|${tool.trim()}';

  Future<void> ensureIdentityInheritsApp(String profileId, String tool) async {
    final trimmedIdentity = profileId.trim();
    final trimmedTool = tool.trim();
    if (trimmedIdentity.isEmpty || trimmedTool.isEmpty) return;
    await _identityInheritLocks.synchronized(
      _identityInheritLockKey(trimmedIdentity, trimmedTool),
      () => _ensureIdentityInheritsAppUnlocked(trimmedIdentity, trimmedTool),
    );
  }

  Future<void> _ensureIdentityInheritsAppUnlocked(
    String trimmedIdentity,
    String trimmedTool,
  ) async {
    await ensureAppToolLayout(trimmedTool);
    final identityRoot = identityToolDir(trimmedIdentity, trimmedTool);
    await _fs.ensureDir(identityRoot);
    await _ensureInheritedChild(
      childName: 'agents',
      parentToolRoot: appToolRoot(trimmedTool),
      ownToolRoot: identityRoot,
    );
  }

  Future<void> ensureWorkspaceConfigInheritsApp(
    String workspaceId,
    String tool,
  ) async {
    final trimmedWorkspace = workspaceId.trim();
    final trimmedTool = tool.trim();
    if (trimmedWorkspace.isEmpty || trimmedTool.isEmpty) return;
    await _workspaceInheritLocks.synchronized(
      _workspaceInheritLockKey(trimmedWorkspace, trimmedTool),
      () => _ensureWorkspaceConfigInheritsAppUnlocked(
        trimmedWorkspace,
        trimmedTool,
      ),
    );
  }

  Future<void> _ensureWorkspaceConfigInheritsAppUnlocked(
    String trimmedWorkspace,
    String trimmedTool,
  ) async {
    await ensureAppToolLayout(trimmedTool);
    final workspaceRoot = workspaceConfigToolDir(trimmedWorkspace, trimmedTool);
    await _fs.ensureDir(workspaceRoot);
    await _ensureInheritedChild(
      childName: 'agents',
      parentToolRoot: appToolRoot(trimmedTool),
      ownToolRoot: workspaceRoot,
    );
  }

  Future<void> ensureSessionRuntimeInheritsWorkspace(
    String workspaceId,
    String sessionId,
    String tool, {
    String? memberId,
  }) async {
    final trimmedWorkspace = workspaceId.trim();
    final trimmedSession = sessionId.trim();
    final trimmedTool = tool.trim();
    if (trimmedWorkspace.isEmpty ||
        trimmedSession.isEmpty ||
        trimmedTool.isEmpty) {
      return;
    }
    await _workspaceInheritLocks.synchronized(
      _workspaceInheritLockKey(trimmedWorkspace, trimmedTool),
      () async {
        await _ensureWorkspaceConfigInheritsAppUnlocked(
          trimmedWorkspace,
          trimmedTool,
        );
        final sessionRoot = sessionRuntimeToolDir(
          trimmedWorkspace,
          trimmedSession,
          trimmedTool,
          memberId: memberId,
        );
        await _fs.ensureDir(sessionRoot);
        final workspaceRoot = workspaceConfigToolDir(
          trimmedWorkspace,
          trimmedTool,
        );
        await _ensureInheritedChild(
          childName: 'agents',
          parentToolRoot: workspaceRoot,
          ownToolRoot: sessionRoot,
        );
      },
    );
  }

  Future<void> ensureSessionRuntimeInheritsIdentity(
    String workspaceId,
    String sessionId,
    String profileId,
    String tool, {
    String? memberId,
  }) async {
    final trimmedWorkspace = workspaceId.trim();
    final trimmedSession = sessionId.trim();
    final trimmedIdentity = profileId.trim();
    final trimmedTool = tool.trim();
    if (trimmedWorkspace.isEmpty ||
        trimmedSession.isEmpty ||
        trimmedIdentity.isEmpty ||
        trimmedTool.isEmpty) {
      return;
    }
    await _identityInheritLocks.synchronized(
      _identityInheritLockKey(trimmedIdentity, trimmedTool),
      () async {
        await _ensureIdentityInheritsAppUnlocked(trimmedIdentity, trimmedTool);
        final sessionRoot = sessionRuntimeToolDir(
          trimmedWorkspace,
          trimmedSession,
          trimmedTool,
          memberId: memberId,
        );
        await _fs.ensureDir(sessionRoot);
        final identityRoot = identityToolDir(trimmedIdentity, trimmedTool);
        await _ensureInheritedChild(
          childName: 'agents',
          parentToolRoot: identityRoot,
          ownToolRoot: sessionRoot,
        );
      },
    );
  }

  Future<void> ensureSessionInheritsOpencodePluginDeps(
    String workspaceId,
    String sessionId, {
    String? memberId,
  }) async {
    await ensureSessionInheritsCliCache(
      workspaceId: workspaceId,
      sessionId: sessionId,
      tool: const AgentId('opencode'),
      memberId: memberId,
    );
  }

  /// Inherit CLI runtime cache: global `workspace/cache` → workspace
  /// `config/{tool}` → session tool dir. Empty global dirs are created so the
  /// CLI can fill them on first launch.
  Future<void> ensureSessionInheritsCliCache({
    required String workspaceId,
    required String sessionId,
    required AgentIdentityRef tool,
    String? providerId,
    String? memberId,
  }) async {
    final trimmedWorkspace = workspaceId.trim();
    final trimmedSession = sessionId.trim();
    if (trimmedWorkspace.isEmpty || trimmedSession.isEmpty) return;
    final bindings = WorkspaceCliCache.bindingFor(tool);
    if (bindings.isEmpty) return;

    await _workspaceInheritLocks.synchronized(
      '${_workspaceInheritLockKey(trimmedWorkspace, tool.value)}|cli-cache',
      () async {
        final cache = WorkspaceCliCache(layout: this);
        final workspaceRoot = workspaceConfigToolDir(
          trimmedWorkspace,
          tool.value,
        );
        final sessionRoot = sessionRuntimeToolDir(
          trimmedWorkspace,
          trimmedSession,
          tool.value,
          memberId: memberId,
        );
        await _fs.ensureDir(workspaceRoot);
        await _fs.ensureDir(sessionRoot);
        for (final binding in bindings) {
          final global = cache.globalEntryPath(
            tool: tool.value,
            providerId: providerId,
            cacheRel: binding.cacheRel,
          );
          final workspaceDest = _pathContext.join(
            workspaceRoot,
            binding.toolRel,
          );
          final sessionDest = _pathContext.join(sessionRoot, binding.toolRel);
          await _ensureInheritedPath(
            source: global,
            dest: workspaceDest,
            isFile: binding.isFile,
            keepDirectoryOverride: true,
          );
          await _ensureInheritedPath(
            source: workspaceDest,
            dest: sessionDest,
            isFile: binding.isFile,
          );
        }
      },
    );
  }

  /// Session Codex `.tmp/plugins` and `plugins/cache` inherit the workspace
  /// CLI cache. Empty global dirs are created so Codex can fill them.
  Future<void> ensureSessionOwnsCodexTmpPlugins(
    String workspaceId,
    String sessionId, {
    String? memberId,
  }) async {
    await ensureSessionInheritsCliCache(
      workspaceId: workspaceId,
      sessionId: sessionId,
      tool: const AgentId('codex'),
      memberId: memberId,
    );
  }

  Future<AgentFileStat> _lstat(String path) {
    final fs = _fs;
    if (fs is AgentSymlinkFileSystem) {
      return (fs as AgentSymlinkFileSystem).lstat(path);
    }
    return fs.stat(path);
  }

  static bool _isSymlink(AgentFileStat stat) =>
      stat is AgentSymlinkStat && stat.isSymlink;

  Future<void> _ensureInheritedPath({
    required String source,
    required String dest,
    required bool isFile,
    bool keepDirectoryOverride = false,
  }) async {
    if (isFile) {
      await _fs.ensureDir(_pathContext.dirname(source));
    } else if (!(await _lstat(source)).exists) {
      await _fs.ensureDir(source);
    }
    await _fs.ensureDir(_pathContext.dirname(dest));
    final destStat = await _lstat(dest);
    if (keepDirectoryOverride &&
        destStat.isDirectory &&
        !_isSymlink(destStat)) {
      return;
    }
    if (await _inheritLinkCurrent(source: source, target: dest)) {
      return;
    }
    if (destStat.exists) {
      await _fs.removeRecursive(dest);
    }
    final linked = await _fs.createSymlink(target: source, linkPath: dest);
    if (linked) return;
    if (isFile) {
      if ((await _fs.stat(source)).exists) {
        await _fs.copyFile(source, dest);
      }
      return;
    }
    await _fs.copyTree(source: source, destination: dest);
  }

  Future<void> _ensureInheritedChild({
    required String childName,
    required String parentToolRoot,
    required String ownToolRoot,
    bool preservePopulatedDirectory = false,
  }) async {
    final source = _pathContext.join(parentToolRoot, childName);
    final target = _pathContext.join(ownToolRoot, childName);
    if (!(await _fs.stat(source)).exists) {
      await _fs.ensureDir(source);
    }
    final targetStat = await _fs.stat(target);
    if (preservePopulatedDirectory && targetStat.isDirectory) {
      return;
    }
    if (await _inheritLinkCurrent(source: source, target: target)) {
      if (await _inheritedPathIsAccessible(target)) return;
      await _fs.removeRecursive(target);
    }
    final linked = await _fs.createSymlink(target: source, linkPath: target);
    if (linked) return;
    await _fs.copyTree(source: source, destination: target);
  }

  Future<bool> _inheritedPathIsAccessible(String path) async {
    try {
      if (!(await _fs.stat(path)).exists) return false;
      await _fs.listDir(path);
      return true;
    } on Object {
      return false;
    }
  }

  Future<bool> _inheritLinkCurrent({
    required String source,
    required String target,
  }) async {
    final targetStat = await _lstat(target);
    if (!targetStat.exists) return false;
    final normalizedSource = _pathContext.normalize(
      _pathContext.absolute(source),
    );
    if (_isSymlink(targetStat)) {
      final linkTarget = await _fs.readSymlinkTarget(target);
      if (linkTarget == null) return false;
      return _pathContext.normalize(_pathContext.absolute(linkTarget)) ==
          normalizedSource;
    }
    if (Platform.isWindows && targetStat.isDirectory) {
      final resolvedTarget = await _fs.resolveSymlink(target);
      if (resolvedTarget == null) return false;
      return _pathContext.normalize(resolvedTarget) == normalizedSource;
    }
    return false;
  }
}
