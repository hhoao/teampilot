import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/simple_launch_identity.dart';
import 'package:teampilot/models/team_generation_settings.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/models/workspace_topology.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/expert_hub/local_expert_store.dart';
import 'package:teampilot/services/chat/conversation/prompt_delivery/prompt_delivery.dart';
import 'package:teampilot/services/chat/conversation/prompt_delivery/prompt_delivery_coordinator.dart';
import 'package:teampilot/services/chat/conversation/prompt_delivery/prompt_delivery_store.dart';
import 'package:teampilot/services/chat/team_generation/generated_team_commit_service.dart';
import 'package:teampilot/services/chat/team_generation/generated_team_plan_validator.dart';
import 'package:teampilot/services/chat/team_generation/models/team_generation_job.dart';
import 'package:teampilot/services/chat/team_generation/team_generation_cleanup_service.dart';
import 'package:teampilot/services/chat/team_generation/team_generation_compatibility.dart';
import 'package:teampilot/services/chat/team_generation/team_generation_coordinator.dart';
import 'package:teampilot/services/chat/team_generation/team_generation_handoff_service.dart';
import 'package:teampilot/services/chat/team_generation/team_generation_job_store.dart';
import 'package:teampilot/services/chat/team_generation/team_generation_session_port.dart';
import 'package:teampilot/services/chat/team_generation/team_generation_settings_store.dart';
import 'package:teampilot/services/chat/team_generation/team_target_probe_service.dart';
import 'package:teampilot/services/chat/team_generation/models/team_target_probe.dart';

import '../../../support/in_memory_filesystem.dart';
import '../../../support/post_frame_test_harness.dart';
import '../../../support/test_agent_catalog.dart';

class _RecordingSessionPort implements TeamGenerationSessionPort {
  _RecordingSessionPort({this.kickoffOutcomes}) : failBuilderTitle = false;

  /// When set, each builder deliverTracked consumes the next outcome.
  final List<PortDeliveryOutcome>? kickoffOutcomes;
  final bool failBuilderTitle;
  var _kickoffOutcomeIndex = 0;
  final events = <String>[];
  final phaseTrace = <String>[];
  bool? createScheduleConnect;
  final sessions = <String, AppSession>{};
  final _builderSessionIds = <String>{};

  @override
  Future<SessionPortOpenResult> createBuilder({
    required Workspace workspace,
    required SimpleLaunchIdentity identity,
    required String projectFolderPath,
    required String workingDirectoryPath,
    required String workflowId,
    required String fixedSessionId,
    required String expertKey,
    String emptyDisplayTitleFallback = 'Team Builder',
    bool preserveWorkbenchView = true,
    bool scheduleConnect = true,
  }) async {
    createScheduleConnect = scheduleConnect;
    phaseTrace.add('create');
    events.add('builderCreated:preserveWorkbenchView=$preserveWorkbenchView');
    _builderSessionIds.add(fixedSessionId);
    sessions[fixedSessionId] = AppSession(
      sessionId: fixedSessionId,
      workspaceId: workspace.workspaceId,
      createdAt: 1,
      purpose: SessionPurpose.teamGeneration,
      workflowId: workflowId,
      expertKey: expertKey,
      cli: identity.cli,
    );
    return SessionPortOpenResult(status: 'opened', sessionId: fixedSessionId);
  }

  @override
  Future<SessionPortOpenResult> createDestination({
    required Workspace workspace,
    required TeamProfile team,
    required String projectFolderPath,
    required String workingDirectoryPath,
    required String fixedSessionId,
  }) async {
    events.add('destinationCreated');
    sessions[fixedSessionId] = AppSession(
      sessionId: fixedSessionId,
      workspaceId: workspace.workspaceId,
      createdAt: 1,
      purpose: SessionPurpose.normal,
      sessionTeam: team.id,
    );
    return SessionPortOpenResult(status: 'opened', sessionId: fixedSessionId);
  }

  @override
  Future<SessionPortOpenResult> open(String sessionId) async =>
      SessionPortOpenResult(status: 'opened', sessionId: sessionId);

  @override
  Future<void> select(String sessionId) async {
    events.add('select:$sessionId');
  }

  @override
  Future<void> applyFirstPromptTitle(
    String sessionId,
    String firstPrompt,
  ) async {
    if (failBuilderTitle) throw StateError('title failed');
    events.add('title:$sessionId:$firstPrompt');
  }

  @override
  Future<AppSession?> sessionById(String sessionId) async =>
      sessions[sessionId];

  @override
  Future<void> waitForInputReady(
    String sessionId,
    String memberId, {
    required bool directToPty,
  }) async {
    phaseTrace.add('wait');
  }

  @override
  Future<void> persistHistoryPending(
    String sessionId,
    String memberId,
    String text, {
    required String deliveryId,
  }) async {
    events.add('history:$sessionId:$memberId:$deliveryId:$text');
  }

  @override
  Future<PortDeliveryOutcome> deliverTracked(
    String sessionId,
    String memberId,
    String text, {
    required bool directToPty,
    required String deliveryId,
  }) async {
    if (_builderSessionIds.contains(sessionId)) {
      events.add('deliverTracked:$sessionId:$memberId:$deliveryId:$text');
      final outcomes = kickoffOutcomes;
      if (outcomes != null && outcomes.isNotEmpty) {
        final index = _kickoffOutcomeIndex < outcomes.length
            ? _kickoffOutcomeIndex
            : outcomes.length - 1;
        _kickoffOutcomeIndex++;
        return outcomes[index];
      }
      return const PortDeliveryOutcome(result: 'submitted');
    }
    return const PortDeliveryOutcome(result: 'submitted');
  }

  @override
  Future<bool> deleteBuilder(String sessionId, String workflowId) async {
    events.add('builderDeleted');
    sessions.remove(sessionId);
    return true;
  }

  @override
  Stream<PortActivity> activityStream(String sessionId) =>
      Stream.value(PortActivity(sessionId: sessionId, readyToChat: true));
}

class _RecordingPromptCommands implements PromptDeliveryCommands {
  _RecordingPromptCommands(this.events);

  final List<String> events;

  @override
  Future<void> stage(
    PromptDelivery delivery, {
    required bool Function() canExecute,
  }) async {}

  @override
  Future<PromptSubmissionResult> submit(
    PromptDelivery delivery, {
    required bool Function() canExecute,
    bool Function()? isAcked,
  }) async {
    events.add('prompt:${delivery.seat.memberId}:${delivery.text}');
    return PromptSubmissionResult.submitted;
  }
}

class _RecordingPublisher implements GeneratedTeamStatePublisher {
  _RecordingPublisher(this.events);

  final List<String> events;

  @override
  Future<void> publish({
    required TeamProfile team,
    required Workspace workspace,
  }) async {
    events.add('profilePersisted:${team.id}');
  }
}

class _RecordingProvisioner implements TeamProfileResourceProvisioner {
  @override
  Future<void> provision(TeamProfile team) async {}
}

class _FakeSessionRepository extends Fake implements SessionRepository {
  @override
  Future<Workspace?> updateWorkspaceMemberPlacement(
    String workspaceId,
    String teamId, {
    required MemberTargetAssignments targets,
  }) async => null;
}

void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  test(
    'runs Builder kickoff, commit, destination handoff, and cleanup in order',
    () async {
      final fs = InMemoryFilesystem();
      final layout = WorkspaceLayout(teampilotRoot: '/tp', fs: fs);
      final jobStore = TeamGenerationJobStore(
        fs: fs,
        layout: layout,
        storage: testHomeStorage,
      );
      final settingsStore = TeamGenerationSettingsStore(
        fs: fs,
        pathOverride: '/tp/settings.json',
        storage: testHomeStorage,
      );
      final port = _RecordingSessionPort();
      final events = port.events;
      final promptStore = MemoryPromptDeliveryStore();
      final promptCoordinator = PromptDeliveryCoordinator(
        store: promptStore,
        commands: _RecordingPromptCommands(events),
      );
      final workspace = Workspace(
        workspaceId: 'ws',
        folders: const [WorkspaceFolder(path: '/proj', targetId: 'local')],
        createdAt: 1,
        updatedAt: 1,
      );
      final preset = CliPreset(
        id: 'generator',
        name: 'Generator',
        cli: AgentId('claude'),
        provider: 'official',
        model: 'strong',
        createdAt: 1,
        updatedAt: 1,
      );
      await settingsStore.save(
        TeamGenerationSettings(
          teamMode: TeamMode.mixed,
          modelPool: [
            GenerateModelPoolEntry(
              id: preset.id,
              cli: preset.cli,
              provider: preset.provider,
              model: preset.model,
              effort: preset.effort,
            ),
          ],
        ),
      );
      final compatibility = TeamGenerationCompatibility(
        registry: AgentCatalog.instance,
      );
      final probeService = TeamTargetProbeService(runner: _EmptyProbeRunner());
      final handoff = TeamGenerationHandoffService(
        jobStore: jobStore,
        sessionPort: port,
        promptCoordinator: promptCoordinator,
        promptStore: promptStore,
      );
      final cleanup = TeamGenerationCleanupService(
        jobStore: jobStore,
        sessionPort: port,
        revokeToken: (_) {},
      );
      final profileRepository = testLaunchProfileRepository(
        await Directory.systemTemp.createTemp('team_generation_profiles_'),
      );
      final publisher = _RecordingPublisher(events);
      final commit = GeneratedTeamCommitService(
        jobStore: jobStore,
        expertStore: LocalExpertStore(fs: fs, dirOverride: '/tp/experts'),
        profileRepository: profileRepository,
        sessionRepository: _FakeSessionRepository(),
        resourceProvisioner: _RecordingProvisioner(),
        publisher: publisher,
      );
      final coordinator = TeamGenerationCoordinator(
        jobStore: jobStore,
        settingsStore: settingsStore,
        sessionPort: port,
        compatibility: compatibility,
        probeService: probeService,
        planValidator: GeneratedTeamPlanValidator(),
        handoffService: handoff,
        cleanupService: cleanup,
        commitService: commit,
        uuidFactory: () => 'workflow-12345678',
        presets: () => [preset],
        workspaceResolver: (_) async => workspace,
      );

      final missingGenerator = await coordinator.preflight(
        workspace: workspace,
        originalPrompt: 'Build the release plan',
        generatorCli: null,
      );
      expect(
        missingGenerator.issues.map((issue) => issue.code),
        contains('generator_not_configured'),
      );
      final supportedGenerator = await coordinator.preflight(
        workspace: workspace,
        originalPrompt: 'Build the release plan',
        generatorCli: preset.cli,
      );
      expect(supportedGenerator.ok, isTrue);
      final unsupportedCoordinator = TeamGenerationCoordinator(
        jobStore: jobStore,
        settingsStore: settingsStore,
        sessionPort: port,
        compatibility: TeamGenerationCompatibility(
          registry: TestAgentCatalog(),
        ),
        probeService: probeService,
        planValidator: GeneratedTeamPlanValidator(),
        handoffService: handoff,
        cleanupService: cleanup,
        commitService: commit,
        uuidFactory: () => 'workflow-unsupported',
        presets: () => [preset],
        workspaceResolver: (_) async => workspace,
      );
      final unsupportedGenerator = await unsupportedCoordinator.preflight(
        workspace: workspace,
        originalPrompt: 'Build the release plan',
        generatorCli: preset.cli,
      );
      expect(
        unsupportedGenerator.issues.map((issue) => issue.code),
        contains('generator_launch_unsupported'),
      );

      const originalRequest = 'Build the release plan';
      const expectedKickoff =
          'Build and launch the optimal TeamPilot team for the task below.\n'
          'Follow the managed Team Builder skill and use Team Composer until '
          'finalize_team_generation succeeds.\n\n'
          'Build the release plan';
      final started = await coordinator.start(
        workspace: workspace,
        originalPrompt: originalRequest,
        generatorIdentity: SimpleLaunchIdentity.resolve(
          preset: preset,
          expertKey: 'teampilot/builtin/team-builder',
        ),
        projectFolderPath: '/proj',
        workingDirectoryPath: '/proj',
        folderIds: const ['/proj'],
        targetIds: const ['local'],
      );
      expect(events[0], 'builderCreated:preserveWorkbenchView=false');
      expect(events[1], 'title:${started.builderSessionId}:$originalRequest');
      expect(events[2], 'select:${started.builderSessionId}');
      // Claude pins fixed session ids with --session-id and rejects anything
      // that is not a UUID, so the builder session id must be a UUID.
      expect(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
        ).hasMatch(started.builderSessionId),
        isTrue,
        reason: 'builder session id must be a UUID for claude --session-id',
      );
      // Deterministic: recovery re-derives the same id from the workflow id.
      expect(
        teamGenerationSessionUuid(started.workflowId, 'builder'),
        started.builderSessionId,
      );
      final kickoffId = teamGenerationStableId(
        'teamgen-kickoff-',
        started.workflowId,
      );
      expect(
        events[3],
        'history:${started.builderSessionId}:${started.builderSessionId}:'
        '$kickoffId:$expectedKickoff',
      );
      expect(
        events[4],
        'deliverTracked:${started.builderSessionId}:${started.builderSessionId}:'
        '$kickoffId:$expectedKickoff',
      );

      await jobStore.mutate('ws', started.workflowId, (job) {
        return job.copyWith(
          normalizedPlanJson: const {
            'team': {'name': 'Release Team', 'mode': 'mixed'},
            'members': [
              {
                'name': 'team-lead',
                'role': 'Lead',
                'responsibilities': 'Coordinate release',
                'workingMethod': 'Delegate',
                'presetId': 'generator',
                'replicas': 1,
                'placement': {'local': 1},
              },
              {
                'name': 'builder',
                'role': 'Builder',
                'responsibilities': 'Implement changes',
                'workingMethod': 'Test first',
                'presetId': 'generator',
                'replicas': 1,
                'placement': {'local': 1},
              },
            ],
            'resources': {
              'skillIds': <String>[],
              'pluginIds': <String>[],
              'mcpServerIds': <String>[],
            },
          },
          planRevision: 'plan-rev',
          validatedRevision: 'plan-rev',
          validatedDestinationJson: const {
            'folderId': '/proj',
            'projectFolderPath': '/proj',
            'workingDirectoryPath': '/proj',
            'leadTargetId': 'local',
          },
        );
      });
      final accepted = await jobStore.read('ws', started.workflowId);
      await coordinator.completeAccepted(accepted!, 'finalize-key');

      expect(events[5], startsWith('profilePersisted:'));
      expect(events[6], 'destinationCreated');
      final destinationId = teamGenerationSessionUuid(
        started.workflowId,
        'destination',
      );
      final handoffDeliveryId = teamGenerationStableId(
        'teamgen-prompt-0-',
        started.workflowId,
      );
      expect(events[7], 'select:$destinationId');
      expect(
        events[8],
        'history:$destinationId:team-lead:$handoffDeliveryId:$originalRequest',
      );
      expect(events[9], 'prompt:team-lead:$originalRequest');
      expect(events[10], 'builderDeleted');
      expect(events, hasLength(11));
      expect((await profileRepository.loadTeamProfiles()), hasLength(1));
      expect(
        (await jobStore.read('ws', started.workflowId))!.phase,
        TeamGenerationPhase.complete,
      );
    },
  );

  test(
    'keeps generation job active when builder kickoff CR ACK is unknown',
    () async {
      final fs = InMemoryFilesystem();
      final layout = WorkspaceLayout(teampilotRoot: '/tp', fs: fs);
      final jobStore = TeamGenerationJobStore(
        fs: fs,
        layout: layout,
        storage: testHomeStorage,
      );
      final settingsStore = TeamGenerationSettingsStore(
        fs: fs,
        pathOverride: '/tp/settings.json',
        storage: testHomeStorage,
      );
      final port = _RecordingSessionPort(
        kickoffOutcomes: const [
          PortDeliveryOutcome(result: 'failed', deliveryState: 'failed'),
          PortDeliveryOutcome(
            result: 'failed',
            deliveryState: 'submittedUnknown',
          ),
        ],
      );
      final workspace = Workspace(
        workspaceId: 'ws',
        folders: const [WorkspaceFolder(path: '/proj', targetId: 'local')],
        createdAt: 1,
        updatedAt: 1,
      );
      final preset = CliPreset(
        id: 'generator',
        name: 'Generator',
        cli: AgentId('claude'),
        provider: 'official',
        model: 'strong',
        createdAt: 1,
        updatedAt: 1,
      );
      await settingsStore.save(
        TeamGenerationSettings(
          teamMode: TeamMode.mixed,
          modelPool: [
            GenerateModelPoolEntry(
              id: preset.id,
              cli: preset.cli,
              provider: preset.provider,
              model: preset.model,
              effort: preset.effort,
            ),
          ],
        ),
      );
      final profileRepository = testLaunchProfileRepository(
        await Directory.systemTemp.createTemp('team_generation_profiles_unk_'),
      );
      final events = port.events;
      final promptStore = MemoryPromptDeliveryStore();
      final promptCoordinator = PromptDeliveryCoordinator(
        store: promptStore,
        commands: _RecordingPromptCommands(events),
      );
      final coordinator = TeamGenerationCoordinator(
        jobStore: jobStore,
        settingsStore: settingsStore,
        sessionPort: port,
        compatibility: TeamGenerationCompatibility(
          registry: AgentCatalog.instance,
        ),
        probeService: TeamTargetProbeService(runner: _EmptyProbeRunner()),
        planValidator: GeneratedTeamPlanValidator(),
        handoffService: TeamGenerationHandoffService(
          jobStore: jobStore,
          sessionPort: port,
          promptCoordinator: promptCoordinator,
          promptStore: promptStore,
        ),
        cleanupService: TeamGenerationCleanupService(
          jobStore: jobStore,
          sessionPort: port,
          revokeToken: (_) {},
        ),
        commitService: GeneratedTeamCommitService(
          jobStore: jobStore,
          expertStore: LocalExpertStore(fs: fs, dirOverride: '/tp/experts'),
          profileRepository: profileRepository,
          sessionRepository: _FakeSessionRepository(),
          resourceProvisioner: _RecordingProvisioner(),
          publisher: _RecordingPublisher(events),
        ),
        uuidFactory: () => 'workflow-unknown-ack',
        presets: () => [preset],
        workspaceResolver: (_) async => workspace,
      );

      final started = await coordinator.start(
        workspace: workspace,
        originalPrompt: 'Build the release plan',
        generatorIdentity: SimpleLaunchIdentity.resolve(
          preset: preset,
          expertKey: 'teampilot/builtin/team-builder',
        ),
        projectFolderPath: '/proj',
        workingDirectoryPath: '/proj',
        folderIds: const ['/proj'],
        targetIds: const ['local'],
      );
      final job = await jobStore.read('ws', started.workflowId);
      expect(job, isNotNull);
      expect(job!.phase, TeamGenerationPhase.planning);
      expect(job.isActive, isTrue);
      expect(
        job.receipts['builderKickoff']!.state,
        TeamGenerationReceiptState.unknown,
      );
      // Retry once after the first unknown/failed kickoff report.
      expect(events.where((e) => e.startsWith('deliverTracked:')).length, 2);
    },
  );

  test('beforeRuntime false skips input wait and kickoff delivery', () async {
    final fs = InMemoryFilesystem();
    final layout = WorkspaceLayout(teampilotRoot: '/tp', fs: fs);
    final jobStore = TeamGenerationJobStore(
      fs: fs,
      layout: layout,
      storage: testHomeStorage,
    );
    final settingsStore = TeamGenerationSettingsStore(
      fs: fs,
      pathOverride: '/tp/settings.json',
      storage: testHomeStorage,
    );
    final port = _RecordingSessionPort();
    final events = port.events;
    final workspace = Workspace(
      workspaceId: 'ws',
      folders: const [WorkspaceFolder(path: '/proj', targetId: 'local')],
      createdAt: 1,
      updatedAt: 1,
    );
    final preset = CliPreset(
      id: 'generator',
      name: 'Generator',
      cli: AgentId('claude'),
      provider: 'official',
      model: 'strong',
      createdAt: 1,
      updatedAt: 1,
    );
    await settingsStore.save(
      TeamGenerationSettings(
        teamMode: TeamMode.mixed,
        modelPool: [
          GenerateModelPoolEntry(
            id: preset.id,
            cli: preset.cli,
            provider: preset.provider,
            model: preset.model,
            effort: preset.effort,
          ),
        ],
      ),
    );
    final profileRepository = testLaunchProfileRepository(
      await Directory.systemTemp.createTemp('team_generation_profiles_gate_'),
    );
    final promptStore = MemoryPromptDeliveryStore();
    final promptCoordinator = PromptDeliveryCoordinator(
      store: promptStore,
      commands: _RecordingPromptCommands(events),
    );
    final coordinator = TeamGenerationCoordinator(
      jobStore: jobStore,
      settingsStore: settingsStore,
      sessionPort: port,
      compatibility: TeamGenerationCompatibility(
        registry: AgentCatalog.instance,
      ),
      probeService: TeamTargetProbeService(runner: _EmptyProbeRunner()),
      planValidator: GeneratedTeamPlanValidator(),
      handoffService: TeamGenerationHandoffService(
        jobStore: jobStore,
        sessionPort: port,
        promptCoordinator: promptCoordinator,
        promptStore: promptStore,
      ),
      cleanupService: TeamGenerationCleanupService(
        jobStore: jobStore,
        sessionPort: port,
        revokeToken: (_) {},
      ),
      commitService: GeneratedTeamCommitService(
        jobStore: jobStore,
        expertStore: LocalExpertStore(fs: fs, dirOverride: '/tp/experts'),
        profileRepository: profileRepository,
        sessionRepository: _FakeSessionRepository(),
        resourceProvisioner: _RecordingProvisioner(),
        publisher: _RecordingPublisher(events),
      ),
      uuidFactory: () => 'workflow-before-runtime',
      presets: () => [preset],
      workspaceResolver: (_) async => workspace,
    );

    final started = await coordinator.start(
      workspace: workspace,
      originalPrompt: 'Build the release plan',
      generatorIdentity: SimpleLaunchIdentity.resolve(
        preset: preset,
        expertKey: 'teampilot/builtin/team-builder',
      ),
      projectFolderPath: '/proj',
      workingDirectoryPath: '/proj',
      folderIds: const ['/proj'],
      targetIds: const ['local'],
      beforeRuntime: (_) async => false,
    );
    expect(started.builderSessionId, isNotEmpty);
    expect(events[0], 'builderCreated:preserveWorkbenchView=false');
    expect(port.createScheduleConnect, isFalse);
    expect(port.phaseTrace, ['create']);
    final stopped = await jobStore.read('ws', started.workflowId);
    expect(stopped, isNotNull);
    expect(stopped!.phase, TeamGenerationPhase.cancelled);
    expect(stopped.isActive, isFalse);
    expect(port.events.any((event) => event.startsWith('select:')), isTrue);
    expect(
      port.events.any((event) => event.startsWith('deliverTracked:')),
      isFalse,
    );
  });

  test(
    'beforeRuntime true waits for input only after the gate returns',
    () async {
      final fs = InMemoryFilesystem();
      final layout = WorkspaceLayout(teampilotRoot: '/tp', fs: fs);
      final jobStore = TeamGenerationJobStore(
        fs: fs,
        layout: layout,
        storage: testHomeStorage,
      );
      final settingsStore = TeamGenerationSettingsStore(
        fs: fs,
        pathOverride: '/tp/settings.json',
        storage: testHomeStorage,
      );
      final port = _RecordingSessionPort();
      final workspace = Workspace(
        workspaceId: 'ws',
        folders: const [WorkspaceFolder(path: '/proj', targetId: 'local')],
        createdAt: 1,
        updatedAt: 1,
      );
      final preset = CliPreset(
        id: 'generator',
        name: 'Generator',
        cli: AgentId('claude'),
        provider: 'official',
        model: 'strong',
        createdAt: 1,
        updatedAt: 1,
      );
      await settingsStore.save(
        TeamGenerationSettings(
          teamMode: TeamMode.mixed,
          modelPool: [
            GenerateModelPoolEntry(
              id: preset.id,
              cli: preset.cli,
              provider: preset.provider,
              model: preset.model,
              effort: preset.effort,
            ),
          ],
        ),
      );
      final profileRepository = testLaunchProfileRepository(
        await Directory.systemTemp.createTemp(
          'team_generation_profiles_gate_ok_',
        ),
      );
      final promptStore = MemoryPromptDeliveryStore();
      final promptCoordinator = PromptDeliveryCoordinator(
        store: promptStore,
        commands: _RecordingPromptCommands(port.events),
      );
      final coordinator = TeamGenerationCoordinator(
        jobStore: jobStore,
        settingsStore: settingsStore,
        sessionPort: port,
        compatibility: TeamGenerationCompatibility(
          registry: AgentCatalog.instance,
        ),
        probeService: TeamTargetProbeService(runner: _EmptyProbeRunner()),
        planValidator: GeneratedTeamPlanValidator(),
        handoffService: TeamGenerationHandoffService(
          jobStore: jobStore,
          sessionPort: port,
          promptCoordinator: promptCoordinator,
          promptStore: promptStore,
        ),
        cleanupService: TeamGenerationCleanupService(
          jobStore: jobStore,
          sessionPort: port,
          revokeToken: (_) {},
        ),
        commitService: GeneratedTeamCommitService(
          jobStore: jobStore,
          expertStore: LocalExpertStore(fs: fs, dirOverride: '/tp/experts'),
          profileRepository: profileRepository,
          sessionRepository: _FakeSessionRepository(),
          resourceProvisioner: _RecordingProvisioner(),
          publisher: _RecordingPublisher(port.events),
        ),
        uuidFactory: () => 'workflow-before-runtime-ok',
        presets: () => [preset],
        workspaceResolver: (_) async => workspace,
      );

      await coordinator.start(
        workspace: workspace,
        originalPrompt: 'Build the release plan',
        generatorIdentity: SimpleLaunchIdentity.resolve(
          preset: preset,
          expertKey: 'teampilot/builtin/team-builder',
        ),
        projectFolderPath: '/proj',
        workingDirectoryPath: '/proj',
        folderIds: const ['/proj'],
        targetIds: const ['local'],
        beforeRuntime: (_) async {
          port.phaseTrace.add('enqueue');
          return true;
        },
      );
      expect(port.createScheduleConnect, isFalse);
      expect(port.events[0], 'builderCreated:preserveWorkbenchView=false');
      expect(port.phaseTrace, ['create', 'enqueue', 'wait']);
    },
  );
}

class _EmptyProbeRunner implements TeamTargetProbeRunner {
  @override
  Future<TeamTargetProbe> probe({
    required Workspace workspace,
    required String targetId,
    required Set<String> cliValues,
  }) async => TeamTargetProbe(
    targetId: targetId,
    status: TeamTargetProbeStatus.available,
    folderIds: const [],
    cliProbes: const [],
  );
}
