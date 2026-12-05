import 'package:flutter/foundation.dart';

/// One remote folder group injected into the workspace base-info prompt.
@immutable
class WorkspaceRemoteFolderInfo {
  const WorkspaceRemoteFolderInfo({
    required this.profileId,
    required this.name,
    required this.endpoint,
    required this.folderPaths,
  });

  final String profileId;
  final String name;
  final String endpoint;
  final List<String> folderPaths;
}

/// Inputs the workspace base-info capability folds into the prompt document.
@immutable
class WorkspaceBaseInfoPromptInputs {
  const WorkspaceBaseInfoPromptInputs({
    this.sshMcpInjected = false,
    this.remoteFolders = const [],
    this.customPromptSections = const [],
  });

  static const empty = WorkspaceBaseInfoPromptInputs();

  final bool sshMcpInjected;
  final List<WorkspaceRemoteFolderInfo> remoteFolders;
  final List<String> customPromptSections;
}
