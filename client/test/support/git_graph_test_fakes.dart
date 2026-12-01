import 'dart:async';

import 'package:teampilot/models/git_graph.dart';
import 'package:teampilot/models/git_status.dart';
import 'package:teampilot/services/git/git_history_actions.dart';
import 'package:teampilot/services/git/git_history_service.dart';
import 'package:teampilot/services/git/git_service.dart';

/// [GitHistoryService] 测试替身：固定 graph 行与提交详情，记录调用参数。
class FakeHistoryForGraph implements GitHistoryService {
  FakeHistoryForGraph({
    this.rows = const [],
    this.detail,
    this.commitFileDiffText =
        'diff --git a/a.dart b/a.dart\n'
        '--- a/a.dart\n'
        '+++ b/a.dart\n'
        '@@ -1 +1 @@\n'
        '-a\n'
        '+b\n',
    this.fullPages = false,
    this.branchInfos = const [],
    this.tagInfos = const [],
  });

  final List<GitGraphRow> rows;
  final GitCommitDetail? detail;

  /// `commitFileDiff` 返回的固定 diff 文本。
  final String commitFileDiffText;

  /// 为真时按请求的 limit 循环填满每页，模拟“仍有更多提交”的大仓库。
  final bool fullPages;

  /// `branches` / `tags` 返回的固定列表。
  final List<GitBranchInfo> branchInfos;
  final List<GitTagInfo> tagInfos;

  int graphCalls = 0;
  Map<String, Object?> lastArgs = {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<GitGraphRow>> graphRows(
    String dir, {
    int limit = GitHistoryService.initialLoadCommits,
    int skip = 0,
    String query = '',
    GitSearchMode mode = GitSearchMode.message,
    String? revisionRange,
  }) async {
    graphCalls++;
    lastArgs = {
      'limit': limit,
      'skip': skip,
      'query': query,
      'mode': mode,
      'revisionRange': revisionRange,
    };
    if (fullPages) {
      return List<GitGraphRow>.generate(limit, (i) => rows[i % rows.length]);
    }
    return rows;
  }

  @override
  Future<GitCommitDetail> commitDetail(String dir, String hash) async =>
      detail!;

  @override
  Future<String> commitFileDiff(
    String dir, {
    required String hash,
    String? parent,
    required String path,
    bool ignoreWhitespace = false,
    bool fullContext = false,
  }) async => commitFileDiffText;

  @override
  Future<List<GitBranchInfo>> branches(String dir) async => branchInfos;

  @override
  Future<List<GitTagInfo>> tags(String dir) async => tagInfos;

  @override
  Future<GitRefsSnapshot> refs(String dir) async =>
      (branches: branchInfos, tags: tagInfos);

  @override
  Future<List<GitStashEntry>> stashList(String dir) async => const [];
}

/// [GitService] 测试替身：固定 `git status` 结果（可变，便于测试中途改
/// HEAD hash / dirtyCount 模拟 agent 写文件或新提交）。
class FakeGitForGraph implements GitService {
  FakeGitForGraph(this.statusResult, {this.diffText = ''});

  GitRepoStatus statusResult;

  /// `diffAgainstHead` 返回的固定 diff 文本。
  final String diffText;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<GitRepoStatus> status(String dir) async => statusResult;

  @override
  Future<String> diffAgainstHead(
    String dir,
    String relativePath, {
    bool ignoreWhitespace = false,
    bool fullContext = false,
    bool untracked = false,
  }) async => diffText;
}

/// [GitHistoryActions] 录制替身：记录调用并可通过 [throwNext] 注入失败。
class RecordingGraphActions implements GitHistoryActions {
  final List<List<String>> calls = [];
  Object? throwNext;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  void _maybeThrow() {
    final t = throwNext;
    if (t != null) throw t;
  }

  @override
  Future<void> createBranchAt(
    String dir,
    String name, {
    required String startPoint,
  }) async {
    calls.add(['branch', name, startPoint]);
    _maybeThrow();
  }

  @override
  Future<void> deleteBranch(
    String dir,
    String name, {
    bool force = false,
  }) async {
    calls.add(['branch', force ? '-D' : '-d', name]);
    _maybeThrow();
  }

  @override
  Future<void> renameBranch(String dir, String oldName, String newName) async {
    calls.add(['rename-branch', oldName, newName]);
    _maybeThrow();
  }

  @override
  Future<void> checkoutBranch(String dir, String name) async {
    calls.add(['checkout-branch', name]);
    _maybeThrow();
  }

  @override
  Future<void> checkoutCommit(String dir, String hash) async {
    calls.add(['checkout-commit', hash]);
    _maybeThrow();
  }

  @override
  Future<void> checkoutRemoteBranch(
    String dir,
    String remote,
    String branch,
  ) async {
    calls.add(['checkout-remote-branch', remote, branch]);
    _maybeThrow();
  }

  @override
  Future<void> checkoutTag(String dir, String name) async {
    calls.add(['checkout-tag', name]);
    _maybeThrow();
  }

  @override
  Future<void> deleteRemoteBranch(
    String dir,
    String remote,
    String branch,
  ) async {
    calls.add(['delete-remote-branch', remote, branch]);
    _maybeThrow();
  }

  @override
  Future<void> mergeIntoCurrent(String dir, String refName) async {
    calls.add(['merge', refName]);
    _maybeThrow();
  }

  @override
  Future<void> deleteTag(String dir, String name) async {
    calls.add(['delete-tag', name]);
    _maybeThrow();
  }

  @override
  Future<void> pushTag(
    String dir,
    String name, {
    String remote = 'origin',
  }) async {
    calls.add(['push-tag', name, remote]);
    _maybeThrow();
  }

  @override
  Future<void> resetTo(
    String dir,
    String ref, {
    required GitResetMode mode,
  }) async {
    calls.add([
      'reset',
      switch (mode) {
        GitResetMode.soft => '--soft',
        GitResetMode.mixed => '--mixed',
        GitResetMode.hard => '--hard',
      },
      ref,
    ]);
    _maybeThrow();
  }

  @override
  Future<void> cherryPick(String dir, String hash) async {
    calls.add(['cherry-pick', hash]);
    _maybeThrow();
  }
}

GitCommitRow graphCommitRow(
  String hash, {
  List<GitRefDecoration> refs = const [],
}) => GitCommitRow(
  edges: const [GitGraphEdge(0, 0, 0)],
  node: const GitGraphNode(0, 0),
  hash: hash,
  parents: const ['p0'],
  authorName: 'A',
  authorEmail: 'a@x',
  authorDate: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
  subject: 's-$hash',
  refs: refs,
);

GitRepoStatus repoStatus({String? headHash}) => GitRepoStatus(
  isRepository: true,
  branch: 'main',
  headHash: headHash,
  upstream: 'origin/main',
  ahead: 1,
  behind: 0,
  hasCommits: true,
);

/// 有暂存与未暂存改动的状态（dirtyCount = 2）。
GitRepoStatus dirtyStatus({String? headHash}) => GitRepoStatus(
  isRepository: true,
  branch: 'main',
  headHash: headHash,
  upstream: 'origin/main',
  ahead: 0,
  behind: 0,
  hasCommits: true,
  staged: const [
    GitFileChange(path: 'a.dart', kind: GitChangeKind.modified, staged: true),
  ],
  unstaged: const [
    GitFileChange(path: 'b.dart', kind: GitChangeKind.modified, staged: false),
  ],
);

/// 不在 git 工作树内的目录状态。
GitRepoStatus notRepoStatus() =>
    const GitRepoStatus(isRepository: false, hasCommits: false);

/// 每页按 limit 生成满页、且每次 loadMore 都有下一页的 fake：
/// 验证真实滚动链路的分页触发。
class FullPagesChainHistory implements GitHistoryService {
  FullPagesChainHistory({
    this.initialLoadCommits = 300,
    this.loadMoreCommits = 100,
  });

  final int initialLoadCommits;
  final int loadMoreCommits;

  int graphCalls = 0;
  int loadMoreCalls = 0;
  Map<String, Object?> lastArgs = {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<GitGraphRow>> graphRows(
    String dir, {
    int limit = GitHistoryService.initialLoadCommits,
    int skip = 0,
    String query = '',
    GitSearchMode mode = GitSearchMode.message,
    String? revisionRange,
  }) async {
    graphCalls++;
    lastArgs = {'skip': skip};
    if (skip > 0) {
      loadMoreCalls++;
      return List<GitGraphRow>.generate(loadMoreCommits, (i) {
        final n = skip + i;
        return GitCommitRow(
          edges: const [GitGraphEdge(0, 0, 0)],
          node: const GitGraphNode(0, 0),
          hash: 'c$n',
          parents: const [],
          authorName: 'A',
          authorEmail: 'a@x',
          authorDate: DateTime.fromMillisecondsSinceEpoch(
            -n * 1000,
            isUtc: true,
          ),
          subject: 's-$n',
          refs: const [],
        );
      });
    }
    return List<GitGraphRow>.generate(initialLoadCommits, (i) {
      return GitCommitRow(
        edges: const [GitGraphEdge(0, 0, 0)],
        node: const GitGraphNode(0, 0),
        hash: 'c$i',
        parents: const [],
        authorName: 'A',
        authorEmail: 'a@x',
        authorDate: DateTime.fromMillisecondsSinceEpoch(-i * 1000, isUtc: true),
        subject: 's-$i',
        refs: const [],
      );
    });
  }

  @override
  Future<List<GitBranchInfo>> branches(String dir) async => const [];

  @override
  Future<List<GitTagInfo>> tags(String dir) async => const [];

  @override
  Future<GitRefsSnapshot> refs(String dir) async =>
      (branches: const <GitBranchInfo>[], tags: const <GitTagInfo>[]);

  @override
  Future<List<GitStashEntry>> stashList(String dir) async => const [];

  @override
  Future<GitCommitDetail> commitDetail(String dir, String hash) async =>
      throw UnimplementedError();

  @override
  Future<String> commitFileDiff(
    String dir, {
    required String hash,
    String? parent,
    required String path,
    bool ignoreWhitespace = false,
    bool fullContext = false,
  }) async => '';

  @override
  Future<List<String>> remotes(String dir) async => const [];
}

/// 满页 fake 变体：每 6 行插入一个拓扑 spacer 行（模拟 `git log --graph`
/// 的 merge 连线行），使「总行数 > 提交数」，专用于回归分页判据。
class SpacedFullPagesHistory extends FullPagesChainHistory {
  SpacedFullPagesHistory({super.initialLoadCommits, super.loadMoreCommits});

  List<GitGraphRow> _interleave(List<GitGraphRow> commits) {
    final out = <GitGraphRow>[];
    for (var i = 0; i < commits.length; i++) {
      if (i > 0 && i % 6 == 0) {
        out.add(const GitGraphSpacerRow(edges: [GitGraphEdge(0, 0, 0)]));
      }
      out.add(commits[i]);
    }
    return out;
  }

  @override
  Future<List<GitGraphRow>> graphRows(
    String dir, {
    int limit = GitHistoryService.initialLoadCommits,
    int skip = 0,
    String query = '',
    GitSearchMode mode = GitSearchMode.message,
    String? revisionRange,
  }) async {
    // 复用父类产出的「纯提交」页，再按位置穿插 spacer。
    final commits = await super.graphRows(
      dir,
      limit: limit,
      skip: skip,
      query: query,
      mode: mode,
      revisionRange: revisionRange,
    );
    return _interleave(commits);
  }
}

/// 慢速 fake：`graphRows` 每次调用消耗 [gates] 中的一个门（无门或已耗尽
/// 则立即返回），用于复现「面板打开后 git 子进程尚未返回」的加载窗口。
/// status 由 [FakeGitForGraph] 立即返回。
class GatedHistory implements GitHistoryService {
  GatedHistory({this.gates = const [], this.rows = const []});

  /// 按调用序消耗的刷新门；消耗完后不再阻塞。
  final List<Completer<void>> gates;
  final List<GitGraphRow> rows;
  int _calls = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<GitGraphRow>> graphRows(
    String dir, {
    int limit = GitHistoryService.initialLoadCommits,
    int skip = 0,
    String query = '',
    GitSearchMode mode = GitSearchMode.message,
    String? revisionRange,
  }) async {
    if (_calls < gates.length) await gates[_calls].future;
    _calls++;
    return rows;
  }

  @override
  Future<GitRefsSnapshot> refs(String dir) async =>
      (branches: const <GitBranchInfo>[], tags: const <GitTagInfo>[]);

  @override
  Future<List<GitStashEntry>> stashList(String dir) async => const [];

  @override
  Future<List<GitBranchInfo>> branches(String dir) async => const [];

  @override
  Future<List<GitTagInfo>> tags(String dir) async => const [];
}
