import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/cubits/git_cubit.dart';
import 'package:teampilot/models/ai_feature_setting.dart';
import 'package:teampilot/models/git_status.dart';
import 'package:teampilot/services/diff/diff_model.dart';
import 'package:teampilot/services/git/git_service.dart';
import '../support/in_memory_filesystem.dart';

/// Records calls and returns scripted status; never spawns a process.
class _FakeGitService extends GitService {
  _FakeGitService({required this.statusToReturn}) : super();

  GitRepoStatus statusToReturn;
  GitRepoStatus? statusAfterInit;
  final List<String> calls = [];
  GitException? throwOnNext;

  @override
  Future<bool> get isAvailable async => true;

  @override
  Future<GitRepoStatus> status(String dir) async {
    calls.add('status');
    return statusToReturn;
  }

  @override
  Future<List<String>> branches(String dir) async {
    calls.add('branches');
    return ['main', 'dev'];
  }

  Future<void> _record(String op) async {
    calls.add(op);
    final err = throwOnNext;
    if (err != null) {
      throwOnNext = null;
      throw err;
    }
  }

  @override
  Future<void> checkout(String dir, String name) => _record('checkout:$name');

  @override
  Future<void> createBranch(String dir, String name) =>
      _record('createBranch:$name');

  final List<String> commitMessages = [];
  final List<String> amendMessages = [];

  @override
  Future<void> commit(String dir, String message) async {
    commitMessages.add(message);
    await _record('commit');
  }

  @override
  Future<void> init(String dir) async {
    await _record('init:$dir');
    final next = statusAfterInit;
    if (next != null) statusToReturn = next;
  }

  final List<String> initSubmoduleCalls = [];

  @override
  Future<void> initSubmodule(String dir, String relativePath) async {
    initSubmoduleCalls.add('$dir:$relativePath');
  }

  String headCommitMessageToReturn = 'feat: last commit';
  GitException? throwOnHeadCommitMessage;

  @override
  Future<void> commitAmend(String dir, String message) async {
    amendMessages.add(message);
    await _record('commitAmend');
  }

  @override
  Future<String> headCommitMessage(String dir) async {
    calls.add('headCommitMessage');
    final err = throwOnHeadCommitMessage;
    if (err != null) {
      throwOnHeadCommitMessage = null;
      throw err;
    }
    return headCommitMessageToReturn;
  }

  final List<String> discardAllCalls = [];
  final List<List<String>> discardFolderCalls = [];
  final List<List<GitFileChange>> discardFolderChanges = [];

  @override
  Future<void> discardAll(String dir) async {
    discardAllCalls.add(dir);
    await _record('discardAll');
  }

  @override
  Future<void> fetchAll(String dir) => _record('fetchAll');

  @override
  Future<void> discardFolder(
    String dir,
    String folderPath, {
    List<GitFileChange> changes = const [],
  }) async {
    discardFolderCalls.add([dir, folderPath]);
    discardFolderChanges.add(changes);
    await _record('discardFolder');
  }

  final List<List<String>> stagePathsCalls = [];
  final List<List<String>> unstagePathsCalls = [];
  final List<bool> unstageHasCommits = [];
  final List<List<String>> stageBlobCalls = [];
  final List<String> stageBlobTexts = [];
  final List<List<String>> diffStagedPathsCalls = [];
  final List<List<String>> discardPathCalls = [];
  String indexTextToReturn = '';
  bool hasHeadToReturn = true;

  @override
  Future<void> stagePaths(String dir, List<String> paths) async {
    stagePathsCalls.add([...paths]);
  }

  @override
  Future<void> unstagePaths(
    String dir,
    List<String> paths, {
    bool hasCommits = true,
  }) async {
    unstagePathsCalls.add([...paths]);
    unstageHasCommits.add(hasCommits);
  }

  @override
  Future<void> stageBlob(
    String dir,
    String relativePath,
    String text, {
    bool fileMissing = false,
    bool removeIndexEntryWhenEmpty = false,
  }) async {
    stageBlobCalls.add([relativePath, '$fileMissing', '$removeIndexEntryWhenEmpty']);
    stageBlobTexts.add(text);
  }

  @override
  Future<String> readIndexText(String dir, String relativePath) async =>
      indexTextToReturn;

  @override
  Future<bool> hasHeadEntry(String dir, String relativePath) async =>
      hasHeadToReturn;

  @override
  Future<String> diffStagedPaths(String dir, List<String> paths) async {
    diffStagedPathsCalls.add([...paths]);
    return 'staged-diff';
  }

  @override
  Future<void> discardPath(
    String dir,
    String relativePath, {
    required bool untracked,
  }) async {
    discardPathCalls.add([relativePath, '$untracked']);
  }
}

GitRepoStatus _repoWith({
  List<GitFileChange> staged = const [],
  List<GitFileChange> unstaged = const [],
  bool hasCommits = true,
}) {
  return GitRepoStatus(
    isRepository: true,
    branch: 'main',
    hasCommits: hasCommits,
    staged: staged,
    unstaged: unstaged,
  );
}

const _staged = GitFileChange(
  path: 'a.txt',
  kind: GitChangeKind.modified,
  staged: true,
);
const _unstaged = GitFileChange(
  path: 'b.txt',
  kind: GitChangeKind.modified,
  staged: false,
);

const _aiSetting = AiFeatureSetting(
  cli: AgentId('claude'),
  providerId: 'p',
  model: 'm',
);

void main() {
  test(
    'initializeRepository initializes the root and refreshes status',
    () async {
      final service = _FakeGitService(
        statusToReturn: const GitRepoStatus(
          isRepository: false,
          hasCommits: false,
        ),
      )..statusAfterInit = _repoWith();
      final cubit = GitCubit(registry: AgentCatalog.instance, service: service);

      await cubit.setRepoRoot('/repo');
      final initialized = await cubit.initializeRepository();

      expect(initialized, isTrue);
      expect(service.calls, contains('init:/repo'));
      expect(cubit.state.isRepository, isTrue);
      expect(cubit.state.busy, isFalse);

      await cubit.close();
    },
  );

  test(
    'initializeRepository exposes service failures and clears busy',
    () async {
      final service = _FakeGitService(
        statusToReturn: const GitRepoStatus(
          isRepository: false,
          hasCommits: false,
        ),
      )..throwOnNext = GitException('permission denied');
      final cubit = GitCubit(registry: AgentCatalog.instance, service: service);

      await cubit.setRepoRoot('/repo');
      final initialized = await cubit.initializeRepository();

      expect(initialized, isFalse);
      expect(cubit.state.busy, isFalse);
      expect(cubit.state.errorMessage, 'permission denied');

      await cubit.close();
    },
  );

  test('initSubmodule runs on the current root and refreshes', () async {
    final service = _FakeGitService(
      statusToReturn: const GitRepoStatus(isRepository: true),
    );
    final cubit = GitCubit(
      service: service,
      registry: AgentCatalog.instance,
      minOperationVisible: Duration.zero,
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    service.calls.clear();

    final ok = await cubit.initSubmodule('packages/sub');

    expect(ok, isTrue);
    expect(service.initSubmoduleCalls, ['/repo:packages/sub']);
    expect(service.calls, contains('status'));
  });

  test('setRepoRoot refreshes status only; branches load lazily', () async {
    final service = _FakeGitService(statusToReturn: _repoWith());
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);

    await cubit.setRepoRoot('/repo');

    expect(cubit.state.repoRoot, '/repo');
    expect(cubit.state.isRepository, isTrue);
    expect(cubit.state.changesTreeView.rows, isEmpty);
    expect(cubit.state.changesTreeView.selectedCount, 0);
    expect(cubit.state.changesTreeView.totalCount, 0);
    expect(service.calls, contains('status'));
    expect(cubit.state.branches, isEmpty);
    expect(service.calls, isNot(contains('branches')));

    await cubit.ensureBranches();
    expect(cubit.state.branches, ['main', 'dev']);
    expect(service.calls, contains('branches'));

    await cubit.close();
  });

  test('publishes staged, changes and unversioned tree views', () async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _FakeGitService(
        statusToReturn: _repoWith(
          staged: [_staged],
          unstaged: [
            _unstaged,
            const GitFileChange(
              path: 'new.cpp',
              kind: GitChangeKind.untracked,
              staged: false,
            ),
          ],
        ),
      ),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    expect(cubit.state.stagedTreeView.totalCount, 1);
    expect(cubit.state.stagedTreeView.allSelected, isTrue);
    expect(cubit.state.changesTreeView.totalCount, 1);
    expect(cubit.state.unversionedTreeView.totalCount, 1);
  });

  test('discardAll runs git restore . and refreshes', () async {
    final service = _FakeGitService(statusToReturn: _repoWith());
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    await cubit.setRepoRoot('/repo');
    service.calls.clear();

    await cubit.discardAll();

    expect(service.discardAllCalls, ['/repo']);
    expect(service.calls, ['discardAll', 'status']);
    await cubit.close();
  });

  test('discardFolder passes folder path and changes under it', () async {
    const tracked = GitFileChange(
      path: 'src/utils/a.txt',
      kind: GitChangeKind.modified,
      staged: false,
    );
    const untracked = GitFileChange(
      path: 'src/utils/b.txt',
      kind: GitChangeKind.untracked,
      staged: false,
    );
    const other = GitFileChange(
      path: 'docs/c.txt',
      kind: GitChangeKind.modified,
      staged: false,
    );
    final service = _FakeGitService(
      statusToReturn: _repoWith(unstaged: const [tracked, untracked, other]),
    );
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    await cubit.setRepoRoot('/repo');
    service.calls.clear();

    await cubit.discardFolder('src/utils');

    expect(service.discardFolderCalls, [
      ['/repo', 'src/utils'],
    ]);
    expect(service.discardFolderChanges.single, [tracked, untracked]);
    expect(service.calls, ['discardFolder', 'status']);
    await cubit.close();
  });

  test('commit is a no-op when message is blank', () async {
    final service = _FakeGitService(
      statusToReturn: _repoWith(staged: const [_staged]),
    );
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    await cubit.setRepoRoot('/repo');
    service.calls.clear();

    final ok = await cubit.commit();

    expect(ok, isFalse);
    expect(service.calls, isEmpty);
    await cubit.close();
  });

  test('commit is a no-op when the index has no staged paths', () async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _FakeGitService(statusToReturn: _repoWith()),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    cubit.setCommitMessage('feat: x');
    expect(await cubit.commit(), isFalse);
    expect(cubit.state.status.staged, isEmpty);
  });

  test('commit succeeds, clears message, and refreshes', () async {
    final service = _FakeGitService(
      statusToReturn: _repoWith(staged: const [_staged]),
    );
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    await cubit.setRepoRoot('/repo'); // a.txt is staged in the index
    cubit.setCommitMessage('hello');
    service.calls.clear();

    // After the commit the tree is clean.
    service.statusToReturn = _repoWith();

    final ok = await cubit.commit();

    expect(ok, isTrue);
    expect(service.commitMessages, ['hello']);
    expect(service.calls, contains('status')); // refresh after commit
    expect(cubit.state.commitMessage, '');
    expect(cubit.state.status.staged, isEmpty);
    await cubit.close();
  });

  test('mutation failure surfaces an error message', () async {
    final service = _FakeGitService(statusToReturn: _repoWith())
      ..throwOnNext = GitException('boom');
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    await cubit.setRepoRoot('/repo');

    await cubit.discardAll();

    expect(cubit.state.errorMessage, 'boom');
    expect(cubit.state.busy, isFalse);
    await cubit.close();
  });

  test('fetchAll runs fetch and refreshes status', () async {
    final service = _FakeGitService(statusToReturn: _repoWith());
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    await cubit.setRepoRoot('/repo');
    service.calls.clear();

    await cubit.fetchAll();

    expect(service.calls.first, 'fetchAll');
    expect(service.calls.last, 'status');
    expect(cubit.state.busy, isFalse);
    expect(cubit.state.errorMessage, isNull);
    await cubit.close();
  });

  test('fetchAll failure surfaces an error message', () async {
    final service = _FakeGitService(statusToReturn: _repoWith())
      ..throwOnNext = GitException('network down');
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    await cubit.setRepoRoot('/repo');

    await cubit.fetchAll();

    expect(cubit.state.errorMessage, 'network down');
    expect(cubit.state.busy, isFalse);
    await cubit.close();
  });

  test(
    'toggleExpandAllFolders expands then collapses change folders',
    () async {
      final service = _FakeGitService(
        statusToReturn: _repoWith(
          unstaged: const [
            GitFileChange(
              path: 'src/utils/foo.dart',
              kind: GitChangeKind.modified,
              staged: false,
            ),
          ],
        ),
      );
      final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
      await cubit.setRepoRoot('/repo');

      cubit.collapseAllFolders();
      expect(cubit.state.expandedFolderPaths, isEmpty);

      cubit.expandAllFolders();
      expect(cubit.state.expandedFolderPaths, {'src', 'src/utils'});
      expect(cubit.state.allChangeFoldersExpanded, isTrue);

      cubit.toggleExpandAllFolders();
      expect(cubit.state.expandedFolderPaths, isEmpty);

      cubit.toggleExpandAllFolders();
      expect(cubit.state.allChangeFoldersExpanded, isTrue);

      await cubit.close();
    },
  );

  test('refresh after close does not throw', () async {
    final service = _SlowGitService(statusToReturn: _repoWith());
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    final refreshFuture = cubit.setRepoRoot('/repo');
    await cubit.close();
    await refreshFuture;
  });

  test('concurrent ensureBranches share a single git branch call', () async {
    final service = _SlowBranchesGitService(statusToReturn: _repoWith());
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    await cubit.setRepoRoot('/repo');

    // Rapid picker opens while the first load is in flight.
    await Future.wait([
      cubit.ensureBranches(force: true),
      cubit.ensureBranches(force: true),
      cubit.ensureBranches(force: true),
    ]);

    expect(service.calls.where((c) => c == 'branches').length, 1);
    expect(cubit.state.branches, ['main', 'dev']);

    await cubit.close();
  });

  test('concurrent refreshes coalesce into at most one trailing run', () async {
    final service = _SlowGitService(statusToReturn: _repoWith());
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    // First refresh (via setRepoRoot) is in flight; pile on more calls.
    final first = cubit.setRepoRoot('/repo');
    final second = cubit.refresh();
    final third = cubit.refresh();
    await Future.wait([first, second, third]);

    // The initial run plus a single trailing run that catches up the queued
    // calls — never one status call per refresh().
    final statusCalls = service.calls.where((c) => c == 'status').length;
    expect(statusCalls, 2);

    await cubit.close();
  });

  test(
    'setAmend fills the HEAD commit message and restores the draft',
    () async {
      final service = _FakeGitService(statusToReturn: _repoWith());
      service.headCommitMessageToReturn = 'feat: last\n\nbody';
      final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
      await cubit.setRepoRoot('/repo');
      cubit.setCommitMessage('wip');

      await cubit.setAmend(true);

      expect(cubit.state.amend, isTrue);
      expect(cubit.state.commitMessage, 'feat: last\n\nbody');
      expect(service.calls, contains('headCommitMessage'));

      await cubit.setAmend(false);

      expect(cubit.state.amend, isFalse);
      expect(cubit.state.commitMessage, 'wip');
      await cubit.close();
    },
  );

  test('setAmend keeps the draft when HEAD message cannot be read', () async {
    final service = _FakeGitService(statusToReturn: _repoWith());
    service.throwOnHeadCommitMessage = GitException('no HEAD');
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    await cubit.setRepoRoot('/repo');
    cubit.setCommitMessage('wip');

    await cubit.setAmend(true);

    expect(cubit.state.amend, isTrue);
    expect(cubit.state.commitMessage, 'wip');
    await cubit.close();
  });

  test('setAmend is a no-op on an unborn branch', () async {
    final service = _FakeGitService(
      statusToReturn: GitRepoStatus(
        isRepository: true,
        branch: 'main',
        hasCommits: false,
        unstaged: const [_unstaged],
      ),
    );
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    await cubit.setRepoRoot('/repo');
    cubit.setCommitMessage('wip');

    await cubit.setAmend(true);

    expect(cubit.state.amend, isFalse);
    expect(cubit.state.commitMessage, 'wip');
    expect(service.calls, isNot(contains('headCommitMessage')));
    await cubit.close();
  });

  test('amend with selection stages and amends those paths', () async {
    final service = _FakeGitService(
      statusToReturn: _repoWith(staged: const [_staged]),
    );
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    await cubit.setRepoRoot('/repo'); // a.txt is staged in the index
    await cubit.setAmend(true);
    cubit.setCommitMessage('fix: amend');
    service.statusToReturn = _repoWith(); // clean after amend
    service.calls.clear();

    final ok = await cubit.commit();

    expect(ok, isTrue);
    expect(service.amendMessages, ['fix: amend']);
    expect(cubit.state.commitMessage, '');
    expect(cubit.state.amend, isTrue); // sticky after success
    await cubit.close();
  });

  test('amend without selection rewrites the message only', () async {
    final service = _FakeGitService(statusToReturn: _repoWith());
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    await cubit.setRepoRoot('/repo');
    await cubit.setAmend(true);
    cubit.setCommitMessage('fix typo');
    service.calls.clear();

    final ok = await cubit.commit();

    expect(ok, isTrue);
    expect(service.amendMessages, ['fix typo']);
    await cubit.close();
  });

  test('amend is a no-op when the repo has no commits yet', () async {
    final service = _FakeGitService(
      statusToReturn: GitRepoStatus(
        isRepository: true,
        branch: 'main',
        hasCommits: false,
        unstaged: const [_unstaged],
      ),
    );
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    await cubit.setRepoRoot('/repo');
    cubit.debugSetState(cubit.state.copyWith(amend: true));
    cubit.setCommitMessage('msg');
    service.calls.clear();

    final ok = await cubit.commit();

    expect(ok, isFalse);
    expect(service.amendMessages, isEmpty);
    await cubit.close();
  });

  test('amend is a no-op when the message is blank', () async {
    final service = _FakeGitService(
      statusToReturn: _repoWith(staged: const [_staged]),
    );
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    await cubit.setRepoRoot('/repo');
    await cubit.setAmend(true);
    cubit.setCommitMessage('');
    service.calls.clear();

    final ok = await cubit.commit();

    expect(ok, isFalse);
    expect(service.amendMessages, isEmpty);
    await cubit.close();
  });

  group('onHeadChanged', () {
    test('fires with repoRoot after a successful checkout', () async {
      final service = _FakeGitService(statusToReturn: _repoWith());
      final roots = <String>[];
      final cubit = GitCubit(
        registry: AgentCatalog.instance,
        service: service,
        onHeadChanged: roots.add,
      );
      await cubit.setRepoRoot('/repo');
      await cubit.checkoutBranch('dev');
      expect(roots, ['/repo']);
      await cubit.close();
    });

    test('fires after a successful createBranch', () async {
      final service = _FakeGitService(statusToReturn: _repoWith());
      final roots = <String>[];
      final cubit = GitCubit(
        registry: AgentCatalog.instance,
        service: service,
        onHeadChanged: roots.add,
      );
      await cubit.setRepoRoot('/repo');
      await cubit.createBranch('dev');
      expect(roots, ['/repo']);
      await cubit.close();
    });

    test('does not fire when the mutation fails', () async {
      final service = _FakeGitService(statusToReturn: _repoWith())
        ..throwOnNext = GitException('boom');
      final roots = <String>[];
      final cubit = GitCubit(
        registry: AgentCatalog.instance,
        service: service,
        onHeadChanged: roots.add,
      );
      await cubit.setRepoRoot('/repo');
      await cubit.checkoutBranch('dev');
      expect(roots, isEmpty);
      await cubit.close();
    });
  });

  test('tracks active listeners for LRU pinning', () {
    final cubit = GitCubit(
      service: _FakeGitService(
        statusToReturn: const GitRepoStatus(isRepository: true),
      ),
      registry: AgentCatalog.instance,
    );
    addTearDown(cubit.close);

    expect(cubit.hasActiveListeners, isFalse);
    void listener() {}
    cubit.addListener(listener);
    expect(cubit.hasActiveListeners, isTrue);
    cubit.removeListener(listener);
    expect(cubit.hasActiveListeners, isFalse);
  });

  test('stageFile stages the path in the index', () async {
    final service = _FakeGitService(statusToReturn: _repoWith(unstaged: [_unstaged]));
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    expect(await cubit.stageFile(_unstaged), isTrue);
    expect(service.stagePathsCalls, [['b.txt']]);
  });

  test('unstageFile removes the index entry on an unborn branch', () async {
    final service = _FakeGitService(
      statusToReturn: _repoWith(staged: [_staged], hasCommits: false),
    );
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    await cubit.unstageFile(_staged);
    expect(service.unstagePathsCalls, [['a.txt']]);
    expect(service.unstageHasCommits, [false]);
  });

  test('stageHunk writes the worktree hunk into the index blob', () async {
    final service = _FakeGitService(statusToReturn: _repoWith(unstaged: [_unstaged]))
      ..indexTextToReturn = 'left\n';
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    final result = DiffResult(
      rows: [
        const DiffRow(
          kind: DiffRowKind.delete,
          leftText: 'left',
          leftLineNo: 1,
        ),
        const DiffRow(
          kind: DiffRowKind.insert,
          rightText: 'right',
          rightLineNo: 1,
        ),
      ],
      blocks: const [DiffBlock(startRow: 0, endRow: 2, kind: DiffRowKind.modify)],
    );
    expect(
      await cubit.stageHunk('b.txt', result, result.blocks.single),
      isTrue,
    );
    expect(service.stageBlobTexts.single, 'right\n');
    // The default LocalFilesystem cannot see the fake '/repo' path, so the
    // worktree probe reports missing; the blob text still carries the hunk.
    expect(service.stageBlobCalls.single, ['b.txt', 'true', 'false']);
  });

  test('stageHunk keeps the worktree trailing newline for a new file', () async {
    final fs = InMemoryFilesystem();
    await fs.writeString('/repo/new.txt', 'x\n');
    final service = _FakeGitService(
      statusToReturn: _repoWith(unstaged: [_unstaged]),
    )..indexTextToReturn = '';
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: service,
      filesystem: fs,
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    final result = DiffResult(
      rows: const [
        DiffRow(kind: DiffRowKind.insert, rightText: 'x', rightLineNo: 1),
      ],
      blocks: const [
        DiffBlock(startRow: 0, endRow: 1, kind: DiffRowKind.insert),
      ],
    );
    expect(
      await cubit.stageHunk('new.txt', result, result.blocks.single),
      isTrue,
    );
    expect(service.stageBlobTexts.single, 'x\n');
    expect(service.stageBlobCalls.single, ['new.txt', 'false', 'false']);
  });

  test('unstageHunk restores the HEAD side of the hunk into the index', () async {
    final service = _FakeGitService(statusToReturn: _repoWith(staged: [_staged]))
      ..indexTextToReturn = 'right\n'
      ..hasHeadToReturn = false;
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    final result = DiffResult(
      rows: [
        const DiffRow(kind: DiffRowKind.delete, leftText: 'left', leftLineNo: 1),
        const DiffRow(kind: DiffRowKind.insert, rightText: 'right', rightLineNo: 1),
      ],
      blocks: const [DiffBlock(startRow: 0, endRow: 2, kind: DiffRowKind.modify)],
    );
    expect(
      await cubit.unstageHunk('a.txt', result, result.blocks.single),
      isTrue,
    );
    expect(service.stageBlobTexts.single, 'left\n');
    expect(service.stageBlobCalls.single, ['a.txt', 'false', 'true']);
  });

  test('commit uses the index in normal and amend modes', () async {
    final service = _FakeGitService(
      statusToReturn: GitRepoStatus(
        isRepository: true,
        branch: 'main',
        hasCommits: true,
        staged: [_staged],
      ),
    );
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    cubit.setCommitMessage('feat: index');
    expect(await cubit.commit(), isTrue);
    expect(service.commitMessages, ['feat: index']);
    cubit.setAmend(true);
    cubit.setCommitMessage('feat: amended');
    expect(await cubit.commit(), isTrue);
    expect(service.amendMessages, ['feat: amended']);
  });

  test('generateCommitMessage describes the staged index only', () async {
    final service = _FakeGitService(
      statusToReturn: _repoWith(
        staged: [_staged],
        unstaged: [_unstaged],
      ),
    );
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    await cubit.generateCommitMessage(_aiSetting);
    expect(service.diffStagedPathsCalls.single, ['a.txt']);
  });
}

class _SlowGitService extends _FakeGitService {
  _SlowGitService({required super.statusToReturn});

  @override
  Future<GitRepoStatus> status(String dir) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return super.status(dir);
  }
}

class _SlowBranchesGitService extends _FakeGitService {
  _SlowBranchesGitService({required super.statusToReturn});

  @override
  Future<List<String>> branches(String dir) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return super.branches(dir);
  }
}
