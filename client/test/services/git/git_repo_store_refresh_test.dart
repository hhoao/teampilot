import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/git_cubit.dart';
import 'package:teampilot/models/git_status.dart';
import 'package:teampilot/services/git/git_repo_store.dart';

import '../../support/git_graph_test_fakes.dart';
import '../../support/test_runtime_context.dart';

/// 记录 refresh() 调用的状态 cubit 替身（不触达真实 git 服务）。
class _SpyGitCubit extends GitCubit {
  _SpyGitCubit()
    : super(
        service: FakeGitForGraph(repoStatus()),
        registry: AgentCatalog.instance,
      );

  int refreshCalls = 0;

  @override
  Future<void> refresh({bool manual = false}) async {
    refreshCalls++;
  }
}

void main() {
  test('refreshAll fast-paths the active root only within the interval', () {
    var now = DateTime(2026, 1, 1);
    final store = GitRepoStore(
      registry: AgentCatalog.instance,
      cubitFactory: (root, workContext) => _SpyGitCubit(),
      clock: () => now,
    );
    addTearDown(store.dispose);
    final context = testRuntimeContext('/home');

    final a = store.cubitFor('/repo-a', workContext: context) as _SpyGitCubit;
    final b = store.cubitFor('/repo-b', workContext: context) as _SpyGitCubit;

    // 首次：全部预热（agent 未动任何项目时缓存也要温）。
    store.refreshAll(
      ['/repo-a', '/repo-b'],
      workContext: context,
      activeRoot: '/repo-b',
    );
    expect(a.refreshCalls, 1);
    expect(b.refreshCalls, 1);

    // 间隔内：只有选中的 root 跟随 watcher/轮询刷新。
    now = now.add(const Duration(seconds: 5));
    store.refreshAll(
      ['/repo-a', '/repo-b'],
      workContext: context,
      activeRoot: '/repo-b',
    );
    expect(a.refreshCalls, 1, reason: '非选中 root 间隔内不得重刷 status');
    expect(b.refreshCalls, 2);

    // 间隔过后：全部 root 再保缓存一次。
    now = now.add(
      GitRepoStore.backgroundRefreshInterval + const Duration(seconds: 1),
    );
    store.refreshAll(
      ['/repo-a', '/repo-b'],
      workContext: context,
      activeRoot: '/repo-b',
    );
    expect(a.refreshCalls, 2);
    expect(b.refreshCalls, 3);
  });

  test('refreshAll falls back to the first root without a selection', () {
    var now = DateTime(2026, 1, 1);
    final store = GitRepoStore(
      registry: AgentCatalog.instance,
      cubitFactory: (root, workContext) => _SpyGitCubit(),
      clock: () => now,
    );
    addTearDown(store.dispose);
    final context = testRuntimeContext('/home');

    store.refreshAll(['', '/repo-a', '/repo-b'], workContext: context);
    final a = store.cubitFor('/repo-a', workContext: context) as _SpyGitCubit;
    final b = store.cubitFor('/repo-b', workContext: context) as _SpyGitCubit;
    expect(a.refreshCalls, 1, reason: '首次调用预热全部 root');
    expect(b.refreshCalls, 1);

    // 未上报选择（面板未挂载）→ 默认首个 root 全速。
    now = now.add(const Duration(seconds: 5));
    store.refreshAll(['/repo-a', '/repo-b'], workContext: context);
    expect(a.refreshCalls, 2);
    expect(b.refreshCalls, 1);
  });

  test('refreshAll ignores stale selection no longer among roots', () {
    var now = DateTime(2026, 1, 1);
    final store = GitRepoStore(
      registry: AgentCatalog.instance,
      cubitFactory: (root, workContext) => _SpyGitCubit(),
      clock: () => now,
    );
    addTearDown(store.dispose);
    final context = testRuntimeContext('/home');

    final removed =
        store.cubitFor('/removed', workContext: context) as _SpyGitCubit;

    store.refreshAll(
      ['/repo-a', '/repo-b'],
      workContext: context,
      activeRoot: '/removed',
    );
    // activeRoot 不在 roots 内 → 回退首个 root，其余仍走首次预热。
    final a = store.cubitFor('/repo-a', workContext: context) as _SpyGitCubit;
    expect(a.refreshCalls, 1);
    expect(removed.refreshCalls, 0, reason: '失效选择不得刷新已被移除的 root');

    now = now.add(const Duration(seconds: 5));
    store.refreshAll(
      ['/repo-a', '/repo-b'],
      workContext: context,
      activeRoot: '/removed',
    );
    expect(a.refreshCalls, 2, reason: '失效选择回退到首个 root 全速刷新');
    expect(removed.refreshCalls, 0, reason: '失效选择不得刷新已被移除的 root');
  });

  test('single-root workspace keeps the historical full cadence', () {
    var now = DateTime(2026, 1, 1);
    final store = GitRepoStore(
      registry: AgentCatalog.instance,
      cubitFactory: (root, workContext) => _SpyGitCubit(),
      clock: () => now,
    );
    addTearDown(store.dispose);
    final context = testRuntimeContext('/home');

    store.refreshAll(['/repo'], workContext: context);
    final cubit = store.cubitFor('/repo', workContext: context) as _SpyGitCubit;
    expect(cubit.refreshCalls, 1);

    now = now.add(const Duration(seconds: 1));
    store.refreshAll(['/repo'], workContext: context);
    expect(cubit.refreshCalls, 2, reason: '单 root 无降频，行为与历史一致');
  });

  test('notifyHeadChanged publishes the repo root on headChanged', () async {
    final store = GitRepoStore(registry: AgentCatalog.instance);
    addTearDown(store.dispose);
    final seen = <String>[];
    final sub = store.headChanged.listen(seen.add);
    addTearDown(sub.cancel);

    store.notifyHeadChanged('/repo-a');
    store.notifyHeadChanged('  '); // 空白被忽略
    await Future<void>.delayed(Duration.zero);
    expect(seen, ['/repo-a']);
  });

  test('refreshAll keeps changed submodule cubits warm', () {
    var now = DateTime(2026, 1, 1);
    final store = GitRepoStore(
      registry: AgentCatalog.instance,
      cubitFactory: (root, workContext) => _SpyGitCubit(),
      clock: () => now,
    );
    addTearDown(store.dispose);
    final context = testRuntimeContext('/home');

    final parent =
        store.cubitFor('/repo-a', workContext: context) as _SpyGitCubit;
    parent.debugSetState(
      const GitState(
        repoRoot: '/repo-a',
        status: GitRepoStatus(
          isRepository: true,
          unstaged: [
            GitFileChange(
              path: 'packages/sub',
              kind: GitChangeKind.modified,
              staged: false,
              isSubmodule: true,
            ),
          ],
        ),
      ),
    );
    final sub =
        store.cubitFor('/repo-a/packages/sub', workContext: context)
            as _SpyGitCubit;

    store.refreshAll(
      const ['/repo-a'],
      workContext: context,
      activeRoot: '/repo-a',
    );
    expect(parent.refreshCalls, 1);
    expect(sub.refreshCalls, 1);

    now = now.add(const Duration(seconds: 5));
    store.refreshAll(
      const ['/repo-a'],
      workContext: context,
      activeRoot: '/repo-a',
    );
    expect(parent.refreshCalls, 2);
    expect(
      sub.refreshCalls,
      1,
      reason: 'submodule refresh follows the background interval',
    );

    now = now.add(
      GitRepoStore.backgroundRefreshInterval + const Duration(seconds: 1),
    );
    store.refreshAll(
      const ['/repo-a'],
      workContext: context,
      activeRoot: '/repo-a',
    );
    expect(sub.refreshCalls, 2);
  });

  test('refreshAll fast-paths a selected submodule outside roots', () {
    var now = DateTime(2026, 1, 1);
    final store = GitRepoStore(
      registry: AgentCatalog.instance,
      cubitFactory: (root, workContext) => _SpyGitCubit(),
      clock: () => now,
    );
    addTearDown(store.dispose);
    final context = testRuntimeContext('/home');

    final sub =
        store.cubitFor('/repo-a/packages/sub', workContext: context)
            as _SpyGitCubit;

    store.refreshAll(
      const ['/repo-a'],
      workContext: context,
      activeRoot: '/repo-a/packages/sub',
    );
    expect(sub.refreshCalls, 1);

    now = now.add(const Duration(seconds: 5));
    store.refreshAll(
      const ['/repo-a'],
      workContext: context,
      activeRoot: '/repo-a/packages/sub',
    );
    expect(sub.refreshCalls, 2);
  });

  test('does not evict a pinned status cubit', () {
    final store = GitRepoStore(
      registry: AgentCatalog.instance,
      cubitFactory: (root, workContext) => _SpyGitCubit(),
      maxRetained: 2,
    );
    addTearDown(store.dispose);
    final context = testRuntimeContext('/home');

    final a = store.cubitFor('/repo-a', workContext: context) as _SpyGitCubit;
    void listener() {}
    a.addListener(listener);
    final b = store.cubitFor('/repo-b', workContext: context);
    store.cubitFor('/repo-c', workContext: context);

    expect(a.isClosed, isFalse);
    expect(b.isClosed, isTrue);
    a.removeListener(listener);
  });

  test('creating many pinned cubits does not evict them', () {
    final store = GitRepoStore(
      registry: AgentCatalog.instance,
      cubitFactory: (root, workContext) => _SpyGitCubit(),
      maxRetained: 2,
    );
    addTearDown(store.dispose);
    final context = testRuntimeContext('/home');

    final created = <GitCubit>[];
    // 父 root：创建后立刻 pin（模拟面板常驻 pin）。
    final parent = store.cubitFor('/repo-a', workContext: context);
    parent.addListener(() {});
    created.add(parent);
    // 4 个变更子模块：每个创建后立刻 pin（模拟 selector 的 initState/didUpdate）。
    for (var i = 0; i < 4; i++) {
      final cubit = store.cubitFor(
        '/repo-a/packages/sub$i',
        workContext: context,
      );
      cubit.addListener(() {});
      created.add(cubit);
    }

    for (final cubit in created) {
      expect(cubit.isClosed, isFalse, reason: '已 pin 的 cubit 不得被淘汰关闭');
    }
  });

  test('evicts an unpinned cubit only after another is created', () {
    final store = GitRepoStore(
      registry: AgentCatalog.instance,
      cubitFactory: (root, workContext) => _SpyGitCubit(),
      maxRetained: 2,
    );
    addTearDown(store.dispose);
    final context = testRuntimeContext('/home');

    final listeners = <GitCubit, void Function()>{};
    void pin(GitCubit cubit) {
      void listener() {}
      listeners[cubit] = listener;
      cubit.addListener(listener);
    }

    void unpin(GitCubit cubit) {
      final listener = listeners.remove(cubit);
      if (listener != null) cubit.removeListener(listener);
    }

    final a = store.cubitFor('/a', workContext: context);
    final b = store.cubitFor('/b', workContext: context);
    pin(a);
    pin(b);

    // 全部 pin 时创建 c：无可淘汰项 → 暂停淘汰（临时溢出）。
    final c = store.cubitFor('/c', workContext: context);
    pin(c);
    expect(a.isClosed, isFalse);
    expect(b.isClosed, isFalse);
    expect(c.isClosed, isFalse);

    // 解除 b 的 pin 后创建 d：这一轮才淘汰 b。
    unpin(b);
    final d = store.cubitFor('/d', workContext: context);
    pin(d);
    expect(b.isClosed, isTrue, reason: '解除 pin 后才被淘汰');
    expect(a.isClosed, isFalse);
    expect(c.isClosed, isFalse);
    expect(d.isClosed, isFalse);
  });

  test('recreates a closed retained cubit', () {
    final store = GitRepoStore(
      registry: AgentCatalog.instance,
      cubitFactory: (root, workContext) => _SpyGitCubit(),
      maxRetained: 1,
    );
    addTearDown(store.dispose);
    final context = testRuntimeContext('/home');

    final a = store.cubitFor('/a', workContext: context);
    store.cubitFor('/b', workContext: context);
    expect(a.isClosed, isTrue, reason: '容量为 1 时创建 b 会淘汰 a');

    final a2 = store.cubitFor('/a', workContext: context);
    expect(a2.isClosed, isFalse);
    expect(identical(a2, a), isFalse, reason: 'closed 的保留实例必须重建');
  });
}
