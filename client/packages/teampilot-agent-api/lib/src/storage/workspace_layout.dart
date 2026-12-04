import 'package:path/path.dart' as p;

import '../agent_ports.dart';

/// Builder workflow IDs become directory names under
/// `team-generation/<workflowId>/`, so only safe single-segment names pass.
bool isValidTeamGenerationWorkflowId(String value) =>
    RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$').hasMatch(value);

/// Layout seam: throws before path joining when [value] could escape the
/// generation directory.
String requireValidTeamGenerationWorkflowId(String value) {
  if (!isValidTeamGenerationWorkflowId(value)) {
    throw ArgumentError.value(value, 'workflowId', 'invalid workflow id');
  }
  return value;
}

/// Canonical paths for TeamPilot workbench entities under `{teampilotRoot}/workspace/`.
///
/// Each workspace is a self-contained directory; deleting a workspace removes
/// manifest, profile, assets, sessions (metadata + bus + CLI runtime).
///
/// ```
/// workspace/workspaces-index.json   # derived startup snapshot (manifest + session dir ids)
/// workspace/workspaces/{workspaceId}/
///   manifest.json       # Workspace
///   project-config.json # Project-scoped skills/plugins/mcp/extensions
///   compose-drafts.json # Landing and session compose text
///   session-groups.json # manual sidebar session groups
///   sessions-index.json # derived sidebar snapshot (source remains session.json)
///   workbench-layout.json # workbench split-layout snapshot (center+floating)
///   profile.json        # legacy; unused after identity-model removal
///   assets/icon.*       # custom workspace icon
///   config/             # workspace-level CLI overrides
///     mcp/servers.json
///     {tool}/plugins/
///   automations/automations.json  # rules + run history for workspace
///   sessions/{sessionId}/
///     session.json
///     failed-messages.json # outgoing delivery state, outside CLI transcripts
///     bus/mail/{memberId}.jsonl
///     bus/tasks.jsonl
///     runtime/{tool}/           # native / personal PTY CONFIG_DIR
///     runtime/{memberId}/{tool}/ # mixed-mode per-member CONFIG_DIR
///
///   runtime/teams/{teamId}/     # workspace+team CLI warm tier (mixed cursor)
///     cursor/init.json
///     cursor/projects/{slug}/
///     cursor/plugins/...
///   sessions/{sessionId}/runtime/{memberId}/cursor/home/  # mixed cursor HOME
/// ```
class WorkspaceLayout {
  /// [fs] is the filesystem the root lives on (home plane, or a work plane
  /// for remote trees). Required: a missing filesystem means the caller has
  /// not resolved its storage plane, which must fail rather than silently
  /// compute paths against the local disk.
  WorkspaceLayout({
    required this.teampilotRoot,
    required AgentWritableFileSystem fs,
  }) : _fs = fs;

  final String teampilotRoot;
  final AgentWritableFileSystem _fs;

  p.Context get _ctx => _fs.pathContext;

  String get workspaceRootDir => _ctx.join(teampilotRoot, 'workspace');

  /// Cached workspace list for fast home index load; rebuilt when stale or missing.
  String get workspacesIndexFile =>
      _ctx.join(workspaceRootDir, 'workspaces-index.json');

  String get workspacesDir => _ctx.join(workspaceRootDir, 'workspaces');

  String workspaceDir(String workspaceId) =>
      _ctx.join(workspacesDir, workspaceId.trim());

  String manifestFile(String workspaceId) =>
      _ctx.join(workspaceDir(workspaceId), 'manifest.json');

  String profileFile(String workspaceId) =>
      _ctx.join(workspaceDir(workspaceId), 'profile.json');

  /// Project-scoped skills/plugins/mcp/extension bindings.
  String projectConfigFile(String workspaceId) =>
      _ctx.join(workspaceDir(workspaceId), 'project-config.json');

  String composeDraftsFile(String workspaceId) =>
      _ctx.join(workspaceDir(workspaceId), 'compose-drafts.json');

  /// Manual sidebar session groups ("todo" etc.), tag-style membership.
  String sessionGroupsFile(String workspaceId) =>
      _ctx.join(workspaceDir(workspaceId), 'session-groups.json');

  /// Derived sidebar session rows; source of truth remains each session.json.
  String sessionsIndexFile(String workspaceId) =>
      _ctx.join(workspaceDir(workspaceId), 'sessions-index.json');

  /// Persisted workbench split-layout snapshot (center + floating groups).
  String workbenchLayoutFile(String workspaceId) =>
      _ctx.join(workspaceDir(workspaceId), 'workbench-layout.json');

  String assetsDir(String workspaceId) =>
      _ctx.join(workspaceDir(workspaceId), 'assets');

  String workspaceConfigDir(String workspaceId) =>
      _ctx.join(workspaceDir(workspaceId), 'config');

  String workspaceConfigToolDir(String workspaceId, String tool) =>
      _ctx.join(workspaceConfigDir(workspaceId), tool.trim());

  String workspaceAutomationsDir(String workspaceId) =>
      _ctx.join(workspaceDir(workspaceId), 'automations');

  String workspaceAutomationsFile(String workspaceId) =>
      _ctx.join(workspaceAutomationsDir(workspaceId), 'automations.json');

  String sessionsDir(String workspaceId) =>
      _ctx.join(workspaceDir(workspaceId), 'sessions');

  String sessionDir(String workspaceId, String sessionId) =>
      _ctx.join(sessionsDir(workspaceId), sessionId.trim());

  String sessionFile(String workspaceId, String sessionId) =>
      _ctx.join(sessionDir(workspaceId, sessionId), 'session.json');

  /// Session-owned delivery state for optimistic outgoing messages.
  String failedMessagesFile(String workspaceId, String sessionId) =>
      _ctx.join(sessionDir(workspaceId, sessionId), 'failed-messages.json');

  /// Session-owned write-ahead journal for user sends.
  String sendJournalFile(String workspaceId, String sessionId) =>
      _ctx.join(sessionDir(workspaceId, sessionId), 'send-journal.json');

  String busDir(String workspaceId, String sessionId) =>
      _ctx.join(sessionDir(workspaceId, sessionId), 'bus');

  String busMailDir(String workspaceId, String sessionId) =>
      _ctx.join(busDir(workspaceId, sessionId), 'mail');

  String busMailFile(String workspaceId, String sessionId, String memberId) =>
      _ctx.join(busMailDir(workspaceId, sessionId), '${memberId.trim()}.jsonl');

  String busTasksDir(String workspaceId, String sessionId) =>
      _ctx.join(busDir(workspaceId, sessionId), 'tasks');

  String busTasksFile(String workspaceId, String sessionId) =>
      _ctx.join(busTasksDir(workspaceId, sessionId), 'tasks.jsonl');

  /// Generation workflow root: `<workspace>/team-generation/<workflowId>/`.
  String teamGenerationDir(String workspaceId) =>
      _ctx.join(workspaceDir(workspaceId), 'team-generation');

  String teamGenerationWorkflowDir(String workspaceId, String workflowId) =>
      _ctx.join(
        teamGenerationDir(workspaceId),
        requireValidTeamGenerationWorkflowId(workflowId),
      );

  String teamGenerationJobFile(String workspaceId, String workflowId) =>
      _ctx.join(teamGenerationWorkflowDir(workspaceId, workflowId), 'job.json');

  /// Uncommitted workflow payloads (staged catalog resources, probes).
  String teamGenerationStagingDir(String workspaceId, String workflowId) =>
      _ctx.join(teamGenerationWorkflowDir(workspaceId, workflowId), 'staging');
  String sessionRuntimeDir(String workspaceId, String sessionId) =>
      _ctx.join(sessionDir(workspaceId, sessionId), 'runtime');

  /// Workspace-level runtime root (team-scoped children below).
  String workspaceRuntimeDir(String workspaceId) =>
      _ctx.join(workspaceDir(workspaceId), 'runtime');

  /// Per-team runtime root under [workspaceRuntimeDir].
  String workspaceTeamRuntimeDir(String workspaceId, String teamId) =>
      _ctx.join(workspaceRuntimeDir(workspaceId), 'teams', teamId.trim());

  /// Shared CLI warm tier for one team in a workspace (cursor projects, plugins).
  String workspaceRuntimeToolDir(
    String workspaceId,
    String teamId,
    String tool,
  ) => _ctx.join(workspaceTeamRuntimeDir(workspaceId, teamId), tool.trim());

  String workspaceLifecycleManifestPath(
    String workspaceId,
    String teamId,
    String tool,
  ) => _ctx.join(
    workspaceRuntimeToolDir(workspaceId, teamId, tool),
    'init.json',
  );

  String workspaceRuntimeMemberToolDir(
    String workspaceId,
    String teamId,
    String memberId,
    String tool,
  ) => _ctx.join(
    workspaceTeamRuntimeDir(workspaceId, teamId),
    memberId.trim(),
    tool.trim(),
  );

  /// PTY CONFIG_DIR for [tool]. Pass [memberId] in mixed team mode.
  String sessionRuntimeToolDir(
    String workspaceId,
    String sessionId,
    String tool, {
    String? memberId,
  }) {
    final trimmedMember = memberId?.trim() ?? '';
    if (trimmedMember.isNotEmpty) {
      return _ctx.join(
        sessionRuntimeDir(workspaceId, sessionId),
        trimmedMember,
        tool.trim(),
      );
    }
    return _ctx.join(sessionRuntimeDir(workspaceId, sessionId), tool.trim());
  }

  String sessionRuntimePluginsDir(
    String workspaceId,
    String sessionId,
    String tool, {
    String? memberId,
  }) => _ctx.join(
    sessionRuntimeToolDir(workspaceId, sessionId, tool, memberId: memberId),
    'plugins',
  );

  /// TeamPilot-owned staging area for CLIs that install plugins themselves.
  String sessionRuntimePluginPoolDir(
    String workspaceId,
    String sessionId,
    String tool, {
    String? memberId,
  }) {
    final trimmedMember = memberId?.trim() ?? '';
    final root = _ctx.join(
      sessionRuntimeDir(workspaceId, sessionId),
      '.teampilot',
    );
    return trimmedMember.isEmpty
        ? _ctx.join(root, tool.trim(), 'plugins')
        : _ctx.join(root, trimmedMember, tool.trim(), 'plugins');
  }

  /// App-managed location for a created git worktree:
  /// `<teampilotRoot>/worktrees/<repoName>/<branch>`. Branch slashes become
  /// nested directories (git accepts the path verbatim).
  String worktreePathFor({required String repoName, required String branch}) =>
      _ctx.join(teampilotRoot, 'worktrees', repoName.trim(), branch.trim());
}
