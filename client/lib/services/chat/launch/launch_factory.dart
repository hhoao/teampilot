import 'dart:async';

import 'package:teampilot_common/agent_id.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'session_launch_service.dart';
import '../../../repositories/ssh_credential_store.dart';
import '../../../repositories/ssh_known_host_repository.dart';
import '../../../repositories/session_repository.dart';
import '../../../repositories/workspace_project_config_repository.dart';
import '../../agent_runtime/production_agent_runtime.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import '../../expert_hub/expert_capability_resolver.dart';
import '../../expert_hub/local_expert_store.dart';
import 'workspace/remote_app_data_materializer.dart';
import '../session/session_lifecycle_service.dart';
import '../../ssh/ssh_client_factory.dart';
import '../../storage/home_storage.dart';
import '../rewind/rewind_work_gate.dart';
import '../rewind/seat_rewind_policy.dart';
import '../../storage/runtime_context.dart';
import 'staging/session_connect_orchestrator.dart';
import 'staging/session_runtime_plan_builder.dart';
import 'staging/manifest/manifest_executor.dart';
import 'workspace/workspace_provision_coordinator.dart';
import 'workspace/workspace_provisioner.dart';
import 'connect/acp_launch_environment.dart';
import 'connect/member_connect_stage.dart';
import 'connect/session_connect_executor.dart';
import 'connect/launch_flow_host_adapter.dart';
import 'connect/session_connect_scheduler.dart';
import 'connect/launch_generation_store.dart';
import 'connect/session_lifecycle_connect_coordinator.dart';
import 'connect/session_shell_connector.dart';
import 'connect/session_ssh_profile_reconnect.dart';
import 'connect/ssh_reconnect_seats.dart';
import 'session/session_default_materializer.dart';
import 'session/session_launch_coordinator.dart';
import 'session/session_launch_workspace_index.dart';
import 'session/session_prompt_metadata_sync.dart';
import 'session/session_persistence_writer.dart';
import 'session/session_tab_surface_coordinator.dart';
import 'session/team_config_launch_validator.dart';

SessionConnectOrchestrator buildSessionConnectOrchestrator({
  required SessionLifecycleService lifecycle,
  required AgentCapabilityCatalog registry,
  required AgentExecutionCapabilities executionCapabilities,
  required SshClientFactory sshClientFactory,
  required SshProfile? Function(String profileId) profileById,
  required Future<RuntimeContext> Function(RuntimeTarget target)
  contextForTarget,
  required RuntimeContext Function() homeContext,
  required RuntimeTarget Function() homeTarget,
  required Future<bool> Function(String targetId) isCredentialOptIn,
  required Future<String?> Function(String targetId, String cliValue)
  cliPathOverride,
  required Future<void> Function(String targetId, String cliValue, String path)
  setCliPathOverride,
  required LocalCredentialsLoader loadLocalCredentials,
  required Future<String> Function(AgentId cli) localCliPath,
  required SessionRuntimePlanBuilder runtimePlanBuilder,
  RemoteResourceLinker? linkResources,
  RemoteRelayProvisioner? provisionRelay,
}) {
  final provisioner = WorkspaceProvisioner(
    registry: registry,
    executionCapabilities: executionCapabilities,
    sshClientFactory: sshClientFactory,
    profileById: profileById,
    contextForTarget: contextForTarget,
    homeContext: homeContext,
    isCredentialOptIn: isCredentialOptIn,
    cliPathOverride: cliPathOverride,
    setCliPathOverride: setCliPathOverride,
    loadLocalCredentials: loadLocalCredentials,
    localCliPath: localCliPath,
    linkResources: linkResources,
    provisionRelay: provisionRelay,
    configProfileFactory: lifecycle.configProfileServiceFor,
  );

  final workspaceProvision = WorkspaceProvisionCoordinator(
    provisioner: provisioner,
    homeTarget: homeTarget,
  );

  final manifestExecutor = ManifestExecutor(
    sshClientFactory: sshClientFactory,
    profileById: profileById,
  );

  return SessionConnectOrchestrator(
    lifecycle: lifecycle,
    workspaceProvision: workspaceProvision,
    configProfileFor: lifecycle.configProfileServiceFor,
    homeContext: homeContext,
    manifestExecutor: manifestExecutor,
    runtimePlanBuilder: runtimePlanBuilder,
    registry: registry,
  );
}

/// Local-default orchestrator when [ChatCubit] is constructed without explicit
/// wiring (tests, lightweight harnesses). Production uses [app_shell] DI.
SessionConnectOrchestrator buildDefaultSessionConnectOrchestrator({
  required SessionLifecycleService lifecycle,
  required HomeStorage storage,
  required AgentCapabilityCatalog registry,
  required Future<String> Function(AgentId cli) localCliPath,
  SessionRuntimePlanBuilder? runtimePlanBuilder,
  SshClientFactory? sshClientFactory,
  SshProfile? Function(String profileId)? profileById,
  RuntimeTarget Function()? homeTarget,
}) {
  RuntimeContext homeContext() {
    final paths = storage.paths;
    return RuntimeContext(
      target: RuntimeTarget.local(),
      filesystem: storage.fs,
      home: storage.home,
      cwd: storage.cwd,
      appDataRoot: paths.basePath,
      paths: paths,
    );
  }

  final builder =
      runtimePlanBuilder ??
      SessionRuntimePlanBuilder(
        expertResolver: ExpertCapabilityResolver(
          installSkill: (_) async => null,
          installPlugin: (_) async => null,
          installMcp: (_) async => null,
          localStore: LocalExpertStore(
            fs: storage.fs,
            dirOverride: storage.paths.memberHubLocalTemplatesDir,
          ),
        ),
        workspaceProjectConfig: WorkspaceProjectConfigRepository(
          storage: storage,
        ),
      );

  return buildSessionConnectOrchestrator(
    lifecycle: lifecycle,
    registry: registry,
    executionCapabilities: registry.executionCapabilities,
    sshClientFactory:
        sshClientFactory ??
        SshClientFactory(
          credentialStore: InMemorySshCredentialStore(),
          knownHostRepository: InMemorySshKnownHostRepository(),
        ),
    profileById: profileById ?? (_) => null,
    contextForTarget: (target) =>
        lifecycle.resolveWorkContextForTargetId(target.id),
    homeContext: homeContext,
    homeTarget: homeTarget ?? RuntimeTarget.local,
    isCredentialOptIn: (_) async => false,
    cliPathOverride: (_, __) async => null,
    setCliPathOverride: (_, __, ___) async {},
    loadLocalCredentials: (_) async => const [],
    localCliPath: localCliPath,
    runtimePlanBuilder: builder,
  );
}

/// Builds the complete session launch graph at the application composition
/// root. The service is the typed preparation/delegate boundary used by the
/// executor, while all queueing and intent collaborators are assembled here.
SessionLaunchService buildSessionLaunchService({
  required SessionLaunchHost host,
  required HomeStorage storage,
  ProductionAgentRuntimeOwner? packageRuntimeOwner,
  AcpRuntimeFactory? acpRuntimeFactory,
  TermuxWorkOpsBlockResolver? termuxWorkOpsBlockFor,
  void Function(
    String workspaceId,
    String sessionId, {
    bool preview,
    bool activate,
  })?
  onSessionTabOpened,
  RewindWorkGate? rewindGate,
  SeatRewindPolicy? rewindPolicy,
  TerminalResourceHost? terminalResources,
}) {
  final dataStore = host.dataStore;
  final postFrame = host.postFrameScheduler;
  final tabStore = host.tabStore;
  final generations = LaunchGenerationStore();
  final persistence = SessionPersistenceWriter(
    repository: host,
    snapshots: host,
    chatState: host,
    tabs: host,
    environment: host,
    dataStore: dataStore,
  );
  final service = SessionLaunchService(
    host,
    storage: storage,
    packageRuntimeOwner: packageRuntimeOwner,
    acpRuntimeFactory: acpRuntimeFactory,
    onSessionTabOpened: onSessionTabOpened,
    generations: generations,
    rewindGate: rewindGate,
    rewindPolicy: rewindPolicy,
    terminalResources: terminalResources,
    // Live mode/config switches write the session row, so the next attach
    // restores them instead of the agent's own default.
    acpSelectionPersister: persistence.persistAcpSelection,
  );
  final shellConnector = SessionShellConnector(
    host,
    service,
    persister: persistence,
    isLocalNative: () => storage.context.mode == StorageBackendMode.native,
    termuxWorkOpsBlockFor: termuxWorkOpsBlockFor,
    packageRuntimeOwner: packageRuntimeOwner,
  );
  final executor = SessionConnectExecutor(
    preparation: service,
    shellConnector: shellConnector,
    onResult: service.onConnectResult,
  );
  final scheduler = SessionConnectScheduler(
    executor: executor,
    postFrame: postFrame,
    isJobValid: service.isValid,
    listener: LaunchFlowHostAdapter(
      beginSessionConnect: host.beginSessionConnect,
      isSessionConnecting: host.isSessionConnecting,
      finishSessionConnect: host.finishSessionConnect,
      pendingMembersForSession: (sessionId) =>
          tabStore.getOpenTabBySessionId(sessionId)?.membersPendingConnect,
    ),
  );
  final tabSurface = SessionTabSurfaceCoordinator(
    host: host,
    tabStore: tabStore,
    generations: generations,
    onSessionTabOpened: onSessionTabOpened,
  );
  SessionLaunchWorkspaceIndex workspaceIndex() => SessionLaunchWorkspaceIndex(
    workspaces: host.stateSnapshot().workspaces,
    sessions: host.stateSnapshot().sessions,
    usesPosixPaths: storage.usesPosixPaths,
  );
  late final MemberConnectStage memberConnect;
  final coordinator = SessionLaunchCoordinator(
    host: host,
    tabStore: tabStore,
    tabSurface: tabSurface,
    scheduler: scheduler,
    workspaceIndex: workspaceIndex,
    generations: generations,
    openMemberIntent:
        (team, member, {SessionRepository? repo, String? workspaceCwd}) =>
            memberConnect.openMemberTab(
              team,
              member,
              repo: repo,
              workspaceCwd: workspaceCwd,
            ),
  );
  final materializer = SessionDefaultMaterializer(
    host: host,
    coordinator: coordinator,
    workspaceIndex: workspaceIndex,
    isTabsEmpty: () => tabStore.activeTabsIsEmpty,
    activeBucketKey: () => tabStore.activeWorkspaceId,
  );
  memberConnect = MemberConnectStage(
    host: host,
    tabStore: tabStore,
    state: () => host.stateSnapshot(),
    materializer: materializer,
    coordinator: coordinator,
    scheduler: scheduler,
    sessionForMemberConnect: service.sessionForMemberConnect,
    disconnectSession: service.disconnectSession,
    ensureSession: service.ensureSession,
    appendLocalTab: service.appendLocalTab,
    ensureActiveSessionTab: service.ensureActiveSessionTab,
    resetTeamConfigValidationSurface: service.resetTeamConfigValidationSurface,
    scheduleTeamConfigValidation: service.scheduleTeamConfigValidation,
    activeTab: () => host.activeTab,
    autoLaunchAllMembersOnConnect: () =>
        host.autoLaunchAllMembersOnConnect?.call() == true,
    workspaceById: service.workspaceById,
    generations: generations,
  );
  final sshReconnect = SessionSshProfileReconnect(
    host: host,
    coordinator: coordinator,
    launchContextFor: service.launchContextFor,
    workspaceIndex: workspaceIndex,
    seats: ChatTabStoreSshReconnectSeats(tabStore),
  );
  final lifecycleCoordinator = SessionLifecycleConnectCoordinator(
    host: host,
    launchContextFor: service.launchContextFor,
    launchWorkTarget: service.launchWorkTarget,
    scheduleMemberConnect: memberConnect.scheduleMemberConnect,
    tabOpen: (sessionId) => tabStore.getOpenTabBySessionId(sessionId) != null,
    closeMemberRemotePlane: (sessionId, memberId) {
      unawaited(
        tabStore
            .getOpenTabBySessionId(sessionId)
            ?.closeMemberRemotePlane(memberId),
      );
    },
  );
  service.configureLaunchComponents(
    connectScheduler: scheduler,
    coordinator: coordinator,
    memberConnect: memberConnect,
    sshReconnect: sshReconnect,
    lifecycleCoordinator: lifecycleCoordinator,
    promptMetadata: SessionPromptMetadataSync(
      host: host,
      state: () => host.stateSnapshot(),
    ),
    teamConfigValidator: TeamConfigLaunchValidator(
      isOfficialProvider: (cli, providerId) async {
        final id = providerId.trim();
        if (id.isEmpty) return false;
        final provider = await host.cliRegistry.hostEnvironment
            .providerCatalogOf(storage)
            .findById(cli, id);
        return provider != null &&
            (provider.isOfficial ||
                provider.category == AppProviderCategory.official);
      },
    ),
  );
  return service;
}
