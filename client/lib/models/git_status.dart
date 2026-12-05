// Local git working-tree state for the source control panel.
//
// Parsed from `git status --porcelain=v2 --branch` (see GitService.status).
// Git runs on the active storage backend (native, WSL, or SSH remote host).

import 'package:equatable/equatable.dart';

/// How a single path changed, mapped from porcelain XY status codes.
enum GitChangeKind { modified, added, deleted, renamed, untracked, conflicted }

/// One changed path, in either the index (staged) or worktree (unstaged) area.
class GitFileChange extends Equatable {
  const GitFileChange({
    required this.path,
    required this.kind,
    required this.staged,
    this.originalPath,
    this.isSubmodule = false,
    this.submoduleCommitChanged = false,
    this.submoduleWorktreeDirty = false,
  });

  /// Path relative to the repository root.
  final String path;

  /// Previous path when [kind] is [GitChangeKind.renamed]; otherwise null.
  final String? originalPath;

  final GitChangeKind kind;

  /// True when this entry comes from the index (staged) area.
  final bool staged;

  /// True when this entry is a Git submodule (gitlink).
  final bool isSubmodule;

  /// True when the submodule's checked-out commit differs from the recorded
  /// gitlink (porcelain v2 `<sub>` field `C`).
  final bool submoduleCommitChanged;

  /// True when the submodule has tracked or untracked content changes
  /// (porcelain v2 `<sub>` field `M` or `U`).
  final bool submoduleWorktreeDirty;

  GitFileChange copyWith({bool? staged, GitChangeKind? kind}) => GitFileChange(
    path: path,
    originalPath: originalPath,
    kind: kind ?? this.kind,
    staged: staged ?? this.staged,
    isSubmodule: isSubmodule,
    submoduleCommitChanged: submoduleCommitChanged,
    submoduleWorktreeDirty: submoduleWorktreeDirty,
  );

  /// Single-letter badge shown in the UI (M/A/D/R/U/?).
  String get badge => switch (kind) {
    GitChangeKind.modified => 'M',
    GitChangeKind.added => 'A',
    GitChangeKind.deleted => 'D',
    GitChangeKind.renamed => 'R',
    GitChangeKind.conflicted => 'U',
    GitChangeKind.untracked => '?',
  };

  @override
  List<Object?> get props => [
    path,
    kind,
    staged,
    originalPath,
    isSubmodule,
    submoduleCommitChanged,
    submoduleWorktreeDirty,
  ];
}

/// Snapshot of a repository's branch and pending changes.
class GitRepoStatus extends Equatable {
  const GitRepoStatus({
    required this.isRepository,
    this.branch,
    this.headHash,
    this.upstream,
    this.ahead = 0,
    this.behind = 0,
    this.hasCommits = true,
    this.staged = const [],
    this.unstaged = const [],
  });

  /// Sentinel for a directory that is not inside a git work tree.
  static const GitRepoStatus notARepository = GitRepoStatus(
    isRepository: false,
    hasCommits: false,
  );

  final bool isRepository;

  /// Current branch name, or null when detached HEAD or on an unborn branch.
  final String? branch;

  /// HEAD commit hash (`# branch.oid`), or null on an unborn branch / unknown.
  /// Cheap change signal for history-heavy refresh gating: committed history
  /// can only change when this moves.
  final String? headHash;
  final String? upstream;
  final int ahead;
  final int behind;

  /// False on an unborn branch (no commits yet); amend is impossible then.
  final bool hasCommits;

  /// Index-area changes (ready to commit).
  final List<GitFileChange> staged;

  /// Worktree-area changes, including untracked files.
  final List<GitFileChange> unstaged;

  bool get hasChanges => staged.isNotEmpty || unstaged.isNotEmpty;

  @override
  List<Object?> get props => [
    isRepository,
    branch,
    headHash,
    upstream,
    ahead,
    behind,
    hasCommits,
    ...staged,
    ...unstaged,
  ];
}
