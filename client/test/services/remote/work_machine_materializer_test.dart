import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/io/filesystem.dart';
import 'package:teampilot/services/remote/materialization_manifest.dart';
import 'package:teampilot/services/remote/work_machine_materializer.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;
import 'package:teampilot_common/agent_id.dart';

import '../../support/in_memory_filesystem.dart';

/// InMemoryFilesystem that counts file-content writes (ancestry copies), so the
/// hash-skip behavior is observable.
class _CountingFs extends InMemoryFilesystem {
  int writeBytesCount = 0;
  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    writeBytesCount++;
    await super.writeBytes(path, bytes);
  }
}

/// InMemoryFilesystem that simulates remote write latency and records the peak
/// number of concurrently in-flight writes (the SFTP round-trip bottleneck).
class _ConcurrencyProbeFs extends InMemoryFilesystem {
  int _inFlight = 0;
  int maxConcurrent = 0;
  int writeBytesCount = 0;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    _inFlight++;
    if (_inFlight > maxConcurrent) maxConcurrent = _inFlight;
    await Future<void>.delayed(const Duration(milliseconds: 10));
    _inFlight--;
    writeBytesCount++;
    await super.writeBytes(path, bytes);
  }
}

final class _CacheExecutionCapabilities implements AgentExecutionCapabilities {
  _CacheExecutionCapabilities(Map<String, List<String>> discardPaths)
    : _capabilities = {
        for (final entry in discardPaths.entries)
          AgentId(entry.key): CacheLayoutCapability(
            [],
            remoteDiscardPaths: entry.value,
          ),
      };

  final Map<AgentId, CacheLayoutCapability> _capabilities;

  @override
  T? capability<T extends AgentCapability>(AgentId id) {
    final capability = _capabilities[id];
    return capability is T ? capability as T : null;
  }

  @override
  Iterable<T> capabilitiesOf<T extends AgentCapability>(AgentId id) {
    final capability = _capabilities[id];
    return capability is T ? <T>[capability as T] : <T>[];
  }

  @override
  kernel.AgentDefinition? definition(AgentId id) => null;

  @override
  kernel.AgentManifest? manifest(AgentId id) => null;

  @override
  Iterable<kernel.AgentDefinition> get all => const [];
}

_CacheExecutionCapabilities _cacheCapabilities(
  Map<String, List<String>> discardPaths,
) => _CacheExecutionCapabilities(discardPaths);

WorkMachineMaterializer _materializer(
  InMemoryFilesystem homeFs,
  InMemoryFilesystem workFs, {
  String homeRoot = '/home',
  String machineRoot = '/remote',
  String tool = 'claude',
  List<String> remoteDiscardPaths = const [],
}) => WorkMachineMaterializer(
  homeFs: homeFs,
  homeRoot: homeRoot,
  workFs: workFs,
  machineRoot: machineRoot,
  manifest: MaterializationManifest(fs: workFs, machineRoot: machineRoot),
  executionCapabilities: _cacheCapabilities({tool: remoteDiscardPaths}),
);

void main() {
  test(
    'materializes ancestry to machineRoot and closes inheritance in-root',
    () async {
      final homeFs = InMemoryFilesystem();
      await homeFs.writeString('/home/cli-defaults/claude/agents/x.md', 'A');
      final workFs = _CountingFs();
      final m = _materializer(homeFs, workFs);

      await m.reconcile(tools: {'claude'}, workspaceId: 'w1');

      // ① ancestry copied under the work machine root
      expect(
        (await workFs.stat('/remote/cli-defaults/claude/agents/x.md')).isFile,
        isTrue,
      );

      // ② session-runtime inherited symlink resolves *within* machineRoot
      await m.ensureSessionInheritance(
        workspaceId: 'w1',
        sessionId: 's1',
        tool: 'claude',
        memberId: 'm1',
      );
      final work = RuntimeLayout(teampilotRoot: '/remote', fs: workFs);
      final sessionAgents = workFs.pathContext.join(
        work.sessionRuntimeToolDir('w1', 's1', 'claude', memberId: 'm1'),
        'agents',
      );
      final target = await workFs.readSymlinkTarget(sessionAgents);
      expect(target, isNotNull);
      expect(target, startsWith('/remote')); // not /home
    },
  );

  test(
    'second reconcile with unchanged content skips re-copy (manifest hit)',
    () async {
      final homeFs = InMemoryFilesystem();
      await homeFs.writeString('/home/cli-defaults/claude/agents/x.md', 'A');
      await homeFs.writeString('/home/cli-defaults/claude/agents/y.md', 'B');
      final workFs = _CountingFs();
      final m = _materializer(homeFs, workFs);

      await m.reconcile(tools: {'claude'}, workspaceId: 'w1');
      expect(workFs.writeBytesCount, 2);

      await m.reconcile(tools: {'claude'}, workspaceId: 'w1');
      expect(workFs.writeBytesCount, 2); // no re-copy
    },
  );

  test(
    'windows home relative keys normalize to POSIX on remote work fs',
    () async {
      final homeFs = InMemoryFilesystem(
        pathContext: p.Context(style: p.Style.windows),
      );
      const homeRoot = r'C:\tp';
      await homeFs.writeString(r'C:\tp\cli-defaults\cursor\agents\x.md', 'A');
      final workFs = _CountingFs();
      final m = _materializer(
        homeFs,
        workFs,
        homeRoot: homeRoot,
        tool: 'cursor',
      );

      await m.reconcile(tools: {'cursor'}, workspaceId: 'w1');

      expect(
        (await workFs.stat('/remote/cli-defaults/cursor/agents/x.md')).isFile,
        isTrue,
      );
    },
  );

  test('changing one file re-copies only that file', () async {
    final homeFs = InMemoryFilesystem();
    await homeFs.writeString('/home/cli-defaults/claude/agents/x.md', 'A');
    await homeFs.writeString('/home/cli-defaults/claude/agents/y.md', 'B');
    final workFs = _CountingFs();
    final m = _materializer(homeFs, workFs);

    await m.reconcile(tools: {'claude'}, workspaceId: 'w1');
    expect(workFs.writeBytesCount, 2);

    await homeFs.writeString(
      '/home/cli-defaults/claude/agents/x.md',
      'A-changed',
    );
    await m.reconcile(tools: {'claude'}, workspaceId: 'w1');
    expect(workFs.writeBytesCount, 3); // only x re-copied
  });

  test(
    'copies subtree files with bounded concurrency instead of serial writes',
    () async {
      final homeFs = InMemoryFilesystem();
      for (var i = 0; i < 12; i++) {
        await homeFs.writeString(
          '/home/cli-defaults/claude/agents/a$i.md',
          'content-$i',
        );
      }
      final workFs = _ConcurrencyProbeFs();
      final m = _materializer(homeFs, workFs);

      await m.reconcile(tools: {'claude'}, workspaceId: 'w1');

      expect(
        workFs.maxConcurrent,
        greaterThan(1),
        reason: 'serial per-file writes were the 50s SFTP bottleneck',
      );
      expect(
        workFs.maxConcurrent,
        lessThanOrEqualTo(WorkMachineMaterializer.copyWriteConcurrency),
        reason: 'writes must stay within the bounded worker pool',
      );
      expect(workFs.writeBytesCount, 12);
    },
  );

  test(
    'projects Codex config without shared caches or repository metadata',
    () async {
      final home = InMemoryFilesystem();
      final work = InMemoryFilesystem();
      const homeRoot = '/home/app/.local/share/com.hhoa.teampilot';
      const workRoot = '/remote/app/.local/share/com.hhoa.teampilot';

      await home.writeString(
        '$homeRoot/cli-defaults/codex/config.toml',
        'model = "gpt-5"',
      );
      await home.writeString(
        '$homeRoot/cli-defaults/codex/.tmp/plugins/enabled/plugin.json',
        '{}',
      );
      await home.writeString(
        '$homeRoot/cli-defaults/codex/.tmp/plugins/.git/objects/pack/large',
        'git object',
      );
      await home.writeString(
        '$homeRoot/cli-defaults/codex/.git/config',
        '[core]',
      );
      await home.writeString(
        '$homeRoot/workspace/workspaces/ws/config/codex/config.toml',
        'approval_policy = "never"',
      );

      await work.writeString(
        '$workRoot/cli-defaults/codex/.tmp/stale',
        'stale',
      );
      await _materializer(
        home,
        work,
        homeRoot: homeRoot,
        machineRoot: workRoot,
        tool: 'codex',
        remoteDiscardPaths: const ['.tmp'],
      ).reconcile(tools: {'codex'}, workspaceId: 'ws');

      expect(
        String.fromCharCodes(
          (await work.readBytes('$workRoot/cli-defaults/codex/config.toml'))!,
        ),
        'model = "gpt-5"',
      );
      expect(
        String.fromCharCodes(
          (await work.readBytes(
            '$workRoot/workspace/workspaces/ws/config/codex/config.toml',
          ))!,
        ),
        'approval_policy = "never"',
      );
      expect(
        await work.readString(
          '$workRoot/cli-defaults/codex/.tmp/plugins/enabled/plugin.json',
        ),
        isNull,
      );
      expect(
        await work.readString('$workRoot/cli-defaults/codex/.tmp/stale'),
        isNull,
      );
      expect(
        await work.readString('$workRoot/cli-defaults/codex/.git/config'),
        isNull,
      );
    },
  );

  test('discards only paths declared by each tool capability', () async {
    final home = InMemoryFilesystem();
    final work = InMemoryFilesystem();
    await home.writeString('/home/cli-defaults/alpha/config.toml', 'alpha');
    await home.writeString('/home/cli-defaults/beta/config.toml', 'beta');
    await work.writeString('/remote/cli-defaults/alpha/scratch/stale', 'stale');
    await work.writeString(
      '/remote/cli-defaults/alpha/nested/cache/stale',
      'stale',
    );
    await work.writeString('/remote/cli-defaults/alpha/keep/config', 'keep');
    await work.writeString('/remote/cli-defaults/beta/scratch/stale', 'keep');
    final m = WorkMachineMaterializer(
      homeFs: home,
      homeRoot: '/home',
      workFs: work,
      machineRoot: '/remote',
      manifest: MaterializationManifest(fs: work, machineRoot: '/remote'),
      executionCapabilities: _cacheCapabilities({
        'alpha': ['scratch', 'nested/cache'],
        'beta': [],
      }),
    );

    await m.reconcile(tools: {'alpha', 'beta'}, workspaceId: 'w1');

    expect(
      await work.readString('/remote/cli-defaults/alpha/scratch/stale'),
      isNull,
    );
    expect(
      await work.readString('/remote/cli-defaults/alpha/nested/cache/stale'),
      isNull,
    );
    expect(
      await work.readString('/remote/cli-defaults/alpha/keep/config'),
      'keep',
    );
    expect(
      await work.readString('/remote/cli-defaults/beta/scratch/stale'),
      'keep',
    );
  });

  // Regression: SFTP lists a symlink to a directory as a non-directory entry
  // (so it becomes a copy candidate), but reading it fails with EISDIR —
  // surfaced as `SftpStatusError(failure)` / `sftp_error` — and aborted the
  // whole launch. The symlink must be skipped, not read.
  test('a symlink to a directory is skipped, not read as a file', () async {
    final homeFs = _DirSymlinkHomeFs();
    await homeFs.writeString('/home/cli-defaults/claude/agents/x.md', 'A');
    await homeFs.directories.add('/home/ai/agents');
    homeFs.symlinks['/home/cli-defaults/claude/agents/agents'] =
        '/home/ai/agents';
    final workFs = _CountingFs();
    final m = _materializer(homeFs, workFs);

    await m.reconcile(tools: {'claude'}, workspaceId: 'w1');

    expect(
      (await workFs.stat('/remote/cli-defaults/claude/agents/x.md')).isFile,
      isTrue,
      reason: 'regular files next to the symlink still copy',
    );
    expect(
      await workFs.stat('/remote/cli-defaults/claude/agents/agents'),
      isA<FsStat>().having((s) => s.exists, 'exists', isFalse),
      reason: 'the directory symlink is not materialized as a file',
    );
  });
}

/// InMemoryFilesystem that behaves like SFTP around a symlink to a directory:
/// the link appears in recursive listings as a non-directory entry, and
/// reading it throws (EISDIR).
class _DirSymlinkHomeFs extends InMemoryFilesystem {
  @override
  Future<List<FsDirEntry>> listDirRecursive(String path) async {
    final entries = await super.listDirRecursive(path);
    for (final key in symlinks.keys) {
      if (key != path && pathContext.isWithin(path, key)) {
        entries.add(
          FsDirEntry(
            name: pathContext.relative(key, from: path),
            isDirectory: false,
          ),
        );
      }
    }
    return entries;
  }

  @override
  Future<List<int>?> readBytes(String path) async {
    final target = symlinks[path];
    if (target != null && directories.contains(target)) {
      throw const FileSystemException('Is a directory');
    }
    return super.readBytes(path);
  }
}
