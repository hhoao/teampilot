import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/git_cubit.dart';
import 'package:teampilot/models/ai_feature_setting.dart';
import 'package:teampilot/models/git_status.dart';
import 'package:teampilot/services/ai_generation/headless_ai_service.dart';
import 'package:teampilot/services/git/git_service.dart';
import '../support/in_memory_filesystem.dart';

class _StubGitService extends GitService {
  _StubGitService(this._diff);
  final String _diff;

  /// Each `diffStagedPaths` invocation's path list (staged index order).
  final List<List<String>> diffStagedPathsCalls = [];

  @override
  Future<bool> get isAvailable async => true;

  @override
  Future<String> diffStagedPaths(String dir, List<String> paths) async {
    diffStagedPathsCalls.add(paths);
    return _diff;
  }
}

const _setting = AiFeatureSetting(
  cli: AgentId('claude'),
  providerId: 'p',
  model: 'm',
);

/// A repo with `a.txt` staged in the index.
GitState _withStaged() => const GitState(
  repoRoot: '/repo',
  status: GitRepoStatus(
    isRepository: true,
    staged: [
      GitFileChange(path: 'a.txt', kind: GitChangeKind.modified, staged: true),
    ],
    unstaged: [],
  ),
);

HeadlessAiService _headless({
  required void Function() onRun,
  bool failResolve = false,
}) {
  return HeadlessAiService(
    registry: AgentCatalog.instance,
    resolveProvider: (_, __) async => null,
    resolveExecutable: (name) async => failResolve ? null : name,
    tempDirFactory: () async => Directory.systemTemp.createTempSync('gc_'),
    resolveProvisionCapability: (_) => null,
    runRuntime: (execution, {required onLine}) async {
      onRun();
      return (
        text: '```\nfeat: generated\n```',
        rawStdout: '```\nfeat: generated\n```',
        exitCode: 0,
      );
    },
    storage: fakeHomeStorage(),
  );
}

void main() {
  test(
    'fills commit message from the AI result, diffing the staged index',
    () async {
      var aiRuns = 0;
      final service = _StubGitService('diff');
      final cubit = GitCubit(
        registry: AgentCatalog.instance,
        service: service,
        headless: _headless(onRun: () => aiRuns++),
      );
      cubit.debugSetState(_withStaged());

      await cubit.generateCommitMessage(_setting);

      expect(service.diffStagedPathsCalls, [
        ['a.txt'],
      ]);
      expect(cubit.state.commitMessage, 'feat: generated');
      expect(cubit.state.generatingCommitMessage, isFalse);
      expect(aiRuns, 1);
    },
  );

  test('sets error on headless failure', () async {
    var aiRuns = 0;
    final service = _StubGitService('diff');
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: service,
      headless: _headless(onRun: () => aiRuns++, failResolve: true),
    );
    cubit.debugSetState(_withStaged());

    await cubit.generateCommitMessage(_setting);

    expect(cubit.state.errorMessage, isNotNull);
    expect(cubit.state.generatingCommitMessage, isFalse);
    expect(service.diffStagedPathsCalls, [
      ['a.txt'],
    ]);
    expect(aiRuns, 0); // headless failed to resolve; run never invoked
  });

  test('no-op when nothing is staged (no diff, no AI call)', () async {
    var aiRuns = 0;
    final service = _StubGitService('diff');
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: service,
      headless: _headless(onRun: () => aiRuns++),
    );
    cubit.debugSetState(const GitState(repoRoot: '/repo'));

    await cubit.generateCommitMessage(_setting);

    expect(cubit.state.commitMessage, '');
    expect(service.diffStagedPathsCalls, isEmpty);
    expect(aiRuns, 0);
  });
}
