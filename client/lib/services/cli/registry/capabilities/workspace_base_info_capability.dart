import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        WorkspaceBaseInfoCapability,
        WorkspaceBaseInfoCapabilityBase,
        WorkspaceBaseInfoPromptInputs,
        WorkspaceRemoteFolderInfo,
        WorkspaceRemoteFolderInfoTarget,
        WorkspaceSeatSnapshot,
        composeWorkspaceBaseInfoPrompt,
        workspaceBaseInfoProviderId;
import 'package:teampilot/models/ssh_profile.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/services/ssh/mcp/session_ssh_mcp_constants.dart';
import 'package:teampilot/services/ssh/mcp/session_ssh_mcp_targets.dart';


List<WorkspaceRemoteFolderInfo> workspaceRemoteFoldersFromTargets(
  Iterable<SessionSshMcpTarget> targets,
) => [
  for (final target in targets)
    WorkspaceRemoteFolderInfoTarget.fromTarget(target),
];

WorkspaceBaseInfoPromptInputs workspaceBaseInfoPromptInputs({
  Map<String, Map<String, Object?>>? extraMcpServers,
  List<WorkspaceFolder> folders = const [],
  SshProfile? Function(String id)? profileOf,
}) {
  final injected = extraMcpServers?[sessionSshMcpServerName] != null;
  final remotes = profileOf == null
      ? const <WorkspaceRemoteFolderInfo>[]
      : workspaceRemoteFoldersFromTargets(
          sessionSshMcpTargetsFromFolders(
            folders: folders,
            profileOf: profileOf,
          ),
        );
  return WorkspaceBaseInfoPromptInputs(
    sshMcpInjected: injected,
    remoteFolders: remotes,
  );
}

/// Builds the prompt input from an SSH MCP target (host-side adaptation).
extension WorkspaceRemoteFolderInfoTarget on WorkspaceRemoteFolderInfo {
  static WorkspaceRemoteFolderInfo fromTarget(SessionSshMcpTarget target) {
    final profile = target.profile;
    return WorkspaceRemoteFolderInfo(
      profileId: profile.id,
      name: profile.name,
      endpoint: '${profile.username}@${profile.host}:${profile.port}',
      folderPaths: target.folderPaths,
    );
  }
}
