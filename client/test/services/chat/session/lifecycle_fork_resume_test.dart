import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/chat/session/session_lifecycle_service.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

void main() {
  late Directory tmp;
  late LocalFilesystem fs;
  late RuntimeLayout layout;
  late SessionRepository repo;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('lifecycle_fork_resume_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    fs = LocalFilesystem();
    layout = RuntimeLayout(teampilotRoot: tmp.path, fs: fs);
    // rootDir override + real-disk layout assertions: storage must ALSO be a
    // LocalFilesystem (mirrors the pre-migration unbound default), so repo
    // writes land on the same disk the test reads.
    repo = SessionRepository(
      registry: AgentCatalog.instance,
      rootDir: tmp.path,
      storage: HomeStorage.forTesting(
        filesystem: fs,
        paths: AppPaths(tmp.path),
        home: tmp.path,
        cwd: tmp.path,
      ),
    );
  });

  test(
    'forked simple claude session pins --resume to the source transcript',
    () async {
      final workspace = await repo.createWorkspace([
        WorkspaceFolder(path: '/tmp/my-workspace'),
      ]);
      final source = (await repo.createSession(
        workspace.workspaceId,
        cli: const AgentId('claude'),
      )).session;
      // clientPinned: the source transcript lives under its own sessionId.
      final bucket = RuntimeLayout.workspaceBucketForPrimaryPath(
        '/tmp/my-workspace',
      );
      final sourceToolDir = layout.sessionRuntimeToolDir(
        workspace.workspaceId,
        source.sessionId,
        'claude',
      );
      await fs.ensureDir(
        fs.pathContext.join(sourceToolDir, 'projects', bucket),
      );
      final transcriptPath = fs.pathContext.join(
        sourceToolDir,
        'projects',
        bucket,
        '${source.sessionId}.jsonl',
      );
      await fs.writeString(
        transcriptPath,
        '{"type":"user","message":{"content":"hi"}}\n',
      );

      final fork = await repo.duplicateSession(
        source.sessionId,
        display: 'Fork',
      );

      // Resume-resolution inputs built exactly the way
      // SessionLifecycleService._resolveResume builds them for a Simple
      // session: taskId == fork id, transcript root == the fork's runtime
      // tool dir, persisted id from nativeSessionIds.
      final ctx = ResumeContext(
        fs: fs,
        toolValue: 'claude',
        taskId: fork.sessionId,
        env: const {},
        transcriptRoots: [
          layout.sessionRuntimeToolDir(
            fork.workspaceId,
            fork.sessionId,
            'claude',
          ),
        ],
        bucket: bucket,
        persistedNativeId: fork.nativeSessionIds['claude'],
      );
      expect(
        await ClaudeAiHistoryCapability().detectNativeId(ctx),
        source.sessionId,
        reason: 'launch must resolve --resume {sourceId} for the fork',
      );

      final service = SessionLifecycleService(
        cliToolRegistry: AgentCatalog.instance,
        appDataBasePath: tmp.path,
        storage: fakeHomeStorage(),
      );
      final liveWorkspace = (await repo.loadWorkspaces()).firstWhere(
        (w) => w.workspaceId == workspace.workspaceId,
      );
      expect(
        await service.hasCliState(fork, workspace: liveWorkspace),
        isTrue,
        reason:
            'hasCliState must see the copied transcript via the persisted '
            'id even though launchState is still created',
      );
    },
  );
}
