import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../../../catalog/catalog_mcp_policy.dart';
import '../../../io/filesystem.dart';
import '../../../provider/cross_machine_credential_bridge.dart';
import '../../../provider/workspace_trust_provisioner.dart';
import '../../../resource/providers/bus_awareness_hook_contribution_provider.dart';
import '../../../resource/providers/endpoint_hook_contribution_provider.dart';
import '../../../resource/providers/extension_hook_contribution_provider.dart';
import '../../../resource/providers/hook_library_contribution_provider.dart';
import '../../../resource/providers/managed_hook_contribution_provider.dart';
import '../../../resource/providers/runtime_event_hook_contribution_provider.dart';
import '../../../storage/home_storage.dart';
import '../../registry/capabilities/provider_session_home.dart';
import '../../registry/cli_tool_registry.dart';
import '../../registry/config_profile/config_profile_context.dart';
import '../../registry/prompt/prompt_hub_service.dart';

/// Host side of the FlashSkyAI provider: live import, workspace trust and
/// session-home materialization.
final class FlashskyaiProviderHost extends FlashskyaiProviderCapability
    implements SessionHomeMaterializer {
  FlashskyaiProviderHost({this.storage});

  /// Home control-plane storage injected at registry construction; required
  /// for workspace-trust provisioning. Null only for `const`-constructed
  /// capabilities outside the registry (tests).
  final HomeStorage? storage;

  static const toolId = FlashskyaiProviderCapability.toolId;
  static const metadataFileName = FlashskyaiProviderCapability.metadataFileName;
  static const settingsFileName = FlashskyaiProviderCapability.settingsFileName;
  static const configDirEnvKey = FlashskyaiProviderCapability.configDirEnvKey;
  static const sessionHomeDirEnvKey =
      FlashskyaiProviderCapability.sessionHomeDirEnvKey;
  static const defaultMetadata = FlashskyaiProviderCapability.defaultMetadata;
  static const defaultProjectConfig =
      FlashskyaiProviderCapability.defaultProjectConfig;

  @override
  Future<ProviderCatalogSnapshot> loadFromLiveSources(
    ProviderCatalogLoadContext context,
  ) => FlashskyaiLiveImport.loadSnapshot(context);

  // ---- Session-home materialization ----

  static String sessionMetadataFile(
    ConfigProfileDelegate delegate,
    String workspaceId,
    String sessionId, {
    String? memberId,
  }) => delegate.joinWork(
    delegate.sessionToolDir(workspaceId, sessionId, toolId, memberId: memberId),
    metadataFileName,
  );

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    final delegate = ctx.paths as ConfigProfileDelegate;
    final scope = ctx.scope;
    final workingDirectory = ctx.workingDirectory ?? '';
    final warnings = <String>[];

    await delegate.layout.ensureAppToolLayout(toolId);
    await _ensureSessionDefaults(
      delegate,
      scope.workspaceId,
      scope.sessionId,
      memberId: scope.memberId,
    );

    await _provisionWorkspaceTrust(
      delegate: delegate,
      workspaceId: scope.workspaceId,
      workingDirectory: workingDirectory,
      additionalDirectories: ctx.additionalDirectories,
    );

    if (ctx.crossMachine) {
      final copied =
          await CrossMachineCredentialBridge.materializeFlashskyaiLlmConfig(
            catalog: ctx.catalog as ConfigProfilePaths,
            work: delegate,
          );
      if (!copied) {
        warnings.add('flashskyai_llm_config_missing');
      }
    }
    await _writeMetadata(
      delegate,
      scope,
      workingDirectory,
      additionalDirectories: ctx.additionalDirectories,
    );

    final appendPromptEnv = await _writeMemberProfiles(
      delegate: delegate,
      scope: scope,
      team: ctx.team,
      members: ctx.members,
      launchedMember: ctx.member,
      forceTeamLeadDelegateMode: ctx.team?.forceTeamLeadDelegateMode ?? false,
      mixed: ctx.team?.teamMode == TeamMode.mixed,
      simple: ctx.isSimple,
      busIdle: ctx.busIdle,
      agentStatus: ctx.agentStatus,
      effortLevel: _resolveFlashskyaiEffort(
        team: ctx.team,
        member: ctx.member,
        model: presetModelId(ctx.preset).isNotEmpty
            ? presetModelId(ctx.preset)
            : (ctx.member?.model ?? ''),
        profileEffort: ctx.preset?.effort ?? '',
      ),
      userHooks: ctx.hooks,
      hookLibraryProvider: ctx.hookLibraryProvider,
      resourceHookProviders: ctx.resourceProviders.hooks,
      promptAlreadyMaterialized: ctx.promptAlreadyMaterialized,
      hooksAlreadyMaterialized: ctx.hooksAlreadyMaterialized,
    );

    final environment = <String, String>{
      ..._teamLaunchEnvironment(delegate, scope),
      ...appendPromptEnv,
    };
    return SessionHomeContribution(
      environment: environment,
      warnings: warnings,
    );
  }

  Future<void> _ensureSessionDefaults(
    ConfigProfileDelegate delegate,
    String workspaceId,
    String sessionId, {
    String? memberId,
  }) async {
    await _ensureSessionDefaultsAt(
      delegate,
      delegate.sessionToolDir(
        workspaceId,
        sessionId,
        toolId,
        memberId: memberId,
      ),
    );
  }

  Future<void> _ensureSessionDefaultsAt(
    ConfigProfileDelegate delegate,
    String memberToolDir,
  ) async {
    final file = delegate.joinWork(memberToolDir, metadataFileName);
    final existing = await delegate.readMetadataFile(file, defaultMetadata);
    await delegate.writeJsonIfChanged(file, {...defaultMetadata, ...existing});
  }

  Future<void> _provisionWorkspaceTrust({
    required ConfigProfileDelegate delegate,
    required String workspaceId,
    required String workingDirectory,
    List<String> additionalDirectories = const [],
  }) {
    final directories = [
      if (workingDirectory.trim().isNotEmpty) workingDirectory.trim(),
      for (final directory in additionalDirectories)
        if (directory.trim().isNotEmpty) directory.trim(),
    ];
    final hook = AgentHostHooks.workspaceTrust;
    if (hook != null) {
      return hook(
        toolId: FlashskyaiProviderCapability.toolId,
        workspaceId: workspaceId,
        directories: directories,
      );
    }
    return WorkspaceTrustProvisioner(
      layout: delegate.layout,
      fs: delegate.fs,
      storage: storage ?? _missingHomeStorage(),
    ).provisionWorkspace(
      workspaceId: workspaceId,
      directories: directories,
      tools: const [FlashskyaiProviderCapability.toolId],
    );
  }

  HomeStorage _missingHomeStorage() {
    throw StateError(
      'FlashskyaiProviderHost was constructed without HomeStorage; '
      'workspace trust provisioning requires storage threaded via '
      'CliBootstrap.',
    );
  }

  Future<Map<String, String>> _writeMemberProfiles({
    required ConfigProfileDelegate delegate,
    required LaunchProfileScope scope,
    required TeamProfile? team,
    required List<TeamMemberConfig> members,
    required TeamMemberConfig? launchedMember,
    required bool forceTeamLeadDelegateMode,
    required bool mixed,
    bool simple = false,
    MemberBusIdleEndpoint? busIdle,
    MemberAgentStatusEndpoint? agentStatus,
    required String effortLevel,
    List<HookEntry> userHooks = const [],
    HookContributionProvider? hookLibraryProvider,
    Iterable<HookContributionProvider> resourceHookProviders = const [],
    bool promptAlreadyMaterialized = false,
    bool hooksAlreadyMaterialized = false,
  }) async {
    final selected = launchedMember;
    if (selected == null || !selected.isValid) {
      await _writeTeamSettings(
        delegate,
        scope,
        effortLevel: effortLevel,
        hooksAlreadyMaterialized: hooksAlreadyMaterialized,
      );
      return const {};
    }
    final appendPromptEnv = <String, String>{};
    await _writeMemberProfile(
      delegate: delegate,
      scope: scope,
      member: selected,
      launchedMember: launchedMember,
      appendPromptEnv: appendPromptEnv,
      forceTeamLeadDelegateMode: forceTeamLeadDelegateMode,
      mixed: mixed,
      simple: simple,
      busIdle: busIdle,
      agentStatus: agentStatus,
      effortLevel: effortLevel,
      userHooks: userHooks,
      hookLibraryProvider: hookLibraryProvider,
      resourceHookProviders: resourceHookProviders,
      promptAlreadyMaterialized: promptAlreadyMaterialized,
      hooksAlreadyMaterialized: hooksAlreadyMaterialized,
    );
    return appendPromptEnv;
  }

  Future<void> _writeTeamSettings(
    ConfigProfileDelegate delegate,
    LaunchProfileScope scope, {
    required String effortLevel,
    bool hooksAlreadyMaterialized = false,
  }) async {
    final file = delegate.joinWork(
      delegate.sessionToolDir(
        scope.workspaceId,
        scope.sessionId,
        toolId,
        memberId: scope.memberId,
      ),
      settingsFileName,
    );
    final teamDefaults = _teamSettings(effortLevel: effortLevel);
    if (await _settingsAlreadyCurrent(delegate, file, teamDefaults)) {
      return;
    }
    var merged = await _teamSettingsMerged(
      delegate,
      file,
      effortLevel: effortLevel,
    );
    if (!hooksAlreadyMaterialized) {
      // Task 18 收敛：无 member 的 team settings 路径同样把扩展 settings-hook
      // 并入统一 writer 渲染（旧 applyExtensionSettings 写盘合并已删除）。
      final memberToolDir = delegate.sessionToolDir(
        scope.workspaceId,
        scope.sessionId,
        toolId,
        memberId: scope.memberId,
      );
      final extensionHooks = await delegate.extensionSettingsHooks(
        memberToolDir,
        tool: toolId,
        teamId: scope.teamId,
      );
      const completer = HookSeatContextCompleter();
      final assembledHooks = await completer.assemble(
        cli: const AgentId('flashskyai'),
        providers: [
          if (extensionHooks.isNotEmpty)
            ExtensionHookContributionProvider(settingsHooks: extensionHooks),
        ],
      );
      final entries = assembledHooks.entries;
      final hookWriter = CliToolRegistry.builtIn().capability<HookCapability>(
        const AgentId('flashskyai'),
      );
      if (hookWriter != null && entries.isNotEmpty) {
        final hooksDir = delegate.joinWork(memberToolDir, 'hooks');
        final result =
            await ManagedHookProvisioner(
              fs: delegate.fs,
              joinWork: delegate.joinWork,
              logPrefix: '[hook-writer] flashskyai',
            ).provision(
              writer: hookWriter,
              entries: entries,
              ctx: HookRenderContext(
                hooksDir: hooksDir,
                runner: delegate.hostEnvironmentForProvision().scriptRunner,
                glueBuilder: const GlueScriptBuilder(),
              ),
            );
        merged = mergeHooksInto(
          merged,
          (result.configFragments['settings.json'] as Map<String, Object?>?) ??
              const <String, Object?>{},
        );
      }
    }
    await delegate.writeJsonIfChanged(file, merged);
  }

  Future<void> _writeMemberProfile({
    required ConfigProfileDelegate delegate,
    required LaunchProfileScope scope,
    required TeamMemberConfig member,
    required TeamMemberConfig? launchedMember,
    required Map<String, String> appendPromptEnv,
    required bool forceTeamLeadDelegateMode,
    required bool mixed,
    bool simple = false,
    MemberBusIdleEndpoint? busIdle,
    MemberAgentStatusEndpoint? agentStatus,
    required String effortLevel,
    List<HookEntry> userHooks = const [],
    HookContributionProvider? hookLibraryProvider,
    Iterable<HookContributionProvider> resourceHookProviders = const [],
    required bool promptAlreadyMaterialized,
    required bool hooksAlreadyMaterialized,
  }) async {
    final memberToolDir = delegate.sessionToolDir(
      scope.workspaceId,
      scope.sessionId,
      toolId,
      memberId: scope.memberId,
    );
    final isLead = TeamMemberNaming.isTeamLead(member);
    if (!promptAlreadyMaterialized) {
      final promptContribution = await const PromptHubService().provisionForCli(
        cli: const AgentId('flashskyai'),
        ctx: PromptMaterializeContext(
          paths: delegate,
          scope: scope,
          member: member,
          forceTeamLeadDelegateMode: forceTeamLeadDelegateMode,
          mixed: mixed,
          additionalDirectories: const [],
        ),
      );
      if (promptContribution.written && member.id == launchedMember?.id) {
        appendPromptEnv.addAll(promptContribution.environment);
      }
    }
    final settingsFile = delegate.joinWork(memberToolDir, settingsFileName);
    var settings = _memberSettings(member, effortLevel: effortLevel);
    settings = MemberRoleProvision.applyTeamSessionPolicy(
      settings,
      mixed: mixed,
    );
    settings = MemberRoleProvision.applyCatalogReadAllows(
      settings,
      claudeEntries: CatalogMcpPolicy.claudeAllowEntries(
        CatalogMcpPolicy.advertisedRegistry(),
      ),
    );
    settings = MemberRoleProvision.applySessionSshMcpAllows(
      settings,
      claudeEntries: SessionSshMcpPolicy.claudeAllowEntries,
    );
    if (!hooksAlreadyMaterialized) {
      // 收敛：agent-status / team-lead delegate / 扩展 settings-hook / bus idle
      // 都先以 neutral HookEntry 进入 Provider → HookAssembler；FlashskyAI
      // 的 bus-idle entry 随后由本 capability 还原为 exit-2 command hook。
      const completer = HookSeatContextCompleter();
      final delegateCommand = await delegate.resolveTeamLeadDelegateHookCommand(
        member,
        memberToolDir,
        forceTeamLeadDelegateMode: isLead && forceTeamLeadDelegateMode,
      );
      final extensionHooks = await delegate.extensionSettingsHooks(
        memberToolDir,
        tool: toolId,
        teamId: simple ? null : scope.teamId,
        workspaceId: simple ? scope.workspaceId : null,
      );
      final assembledHooks = await completer.assemble(
        cli: const AgentId('flashskyai'),
        member: member,
        providers: [
          if (mixed) const BusAwarenessHookContributionProvider(),
          if (mixed && busIdle != null)
            BusIdleHookContributionProvider(
              endpoint: busIdle,
              memberId: member.id,
            ),
          if (agentStatus != null)
            RuntimeEventHookContributionProvider(
              endpoint: agentStatus,
              memberId: member.id,
            ),
          if (delegateCommand != null)
            ManagedHookContributionProvider(
              entries: completer.delegateHooks(commands: [delegateCommand]),
              providerId: 'team-lead-delegate',
            ),
          if (extensionHooks.isNotEmpty)
            ExtensionHookContributionProvider(settingsHooks: extensionHooks),
          ...resourceHookProviders.where(
            (provider) => provider.providerId != 'user-library',
          ),
          hookLibraryProvider ??
              UserHookContributionProvider(entries: userHooks),
        ],
      );
      final entries = assembledHooks.entries;
      final hookWriter = CliToolRegistry.builtIn().capability<HookCapability>(
        const AgentId('flashskyai'),
      );
      if (hookWriter != null && entries.isNotEmpty) {
        final hooksDir = delegate.joinWork(memberToolDir, 'hooks');
        final result =
            await ManagedHookProvisioner(
              fs: delegate.fs,
              joinWork: delegate.joinWork,
              logPrefix: '[hook-writer] flashskyai',
            ).provision(
              writer: hookWriter,
              entries: entries,
              ctx: HookRenderContext(
                hooksDir: hooksDir,
                runner: delegate.hostEnvironmentForProvision().scriptRunner,
                glueBuilder: const GlueScriptBuilder(),
                generatedScriptDirectory: memberToolDir,
              ),
            );
        settings = mergeHooksInto(
          settings,
          (result.configFragments['settings.json'] as Map<String, Object?>?) ??
              const <String, Object?>{},
        );
      }
      settings = await delegate.maybeApplyTeamLeadHooks(
        settings,
        member,
        memberToolDir,
        forceTeamLeadDelegateMode: isLead && forceTeamLeadDelegateMode,
      );
    }
    await delegate.writeSettingsFile(
      settingsFile,
      settings,
      memberToolDir: memberToolDir,
      tool: toolId,
      teamId: simple ? null : scope.teamId,
      workspaceId: simple ? scope.workspaceId : null,
    );
  }

  Future<bool> _settingsAlreadyCurrent(
    ConfigProfileDelegate delegate,
    String path,
    Map<String, Object?> teamDefaults,
  ) async {
    if (!(await delegate.fs.stat(path)).isFile) return false;
    final existing = await delegate.readSettingsFile(path);
    for (final entry in teamDefaults.entries) {
      if (entry.key == 'enabledPlugins') continue;
      if (existing[entry.key] != entry.value) return false;
    }
    return true;
  }

  Future<Map<String, Object?>> _teamSettingsMerged(
    ConfigProfileDelegate delegate,
    String path, {
    required String effortLevel,
  }) async {
    final existing = await delegate.readSettingsFile(path);
    final merged = Map<String, Object?>.from(
      _teamSettings(effortLevel: effortLevel),
    );
    final enabledPlugins = existing['enabledPlugins'];
    if (enabledPlugins is Map && enabledPlugins.isNotEmpty) {
      merged['enabledPlugins'] = enabledPlugins;
    }
    final hooks = existing['hooks'];
    if (hooks is Map && hooks.isNotEmpty) {
      merged['hooks'] = hooks;
    }
    return merged;
  }

  static Map<String, Object?> _teamSettings({required String effortLevel}) {
    return <String, Object?>{
      'skipDangerousModePermissionPrompt': true,
      if (effortLevel.isNotEmpty) 'effortLevel': effortLevel,
    };
  }

  static Map<String, Object?> _memberSettings(
    TeamMemberConfig member, {
    required String effortLevel,
  }) {
    return Map<String, Object?>.from(_teamSettings(effortLevel: effortLevel));
  }

  static String _resolveFlashskyaiEffort({
    required TeamProfile? team,
    required TeamMemberConfig? member,
    required String model,
    String? profileEffort,
  }) {
    if (profileEffort != null && profileEffort.trim().isNotEmpty) {
      return profileEffort.trim();
    }
    const capability = FlashskyaiProviderCapability();
    return resolveLaunchEffort(
      capability: capability,
      cli: const AgentId('flashskyai'),
      context: EffortResolveContext(team: team, member: member, model: model),
    );
  }

  Future<void> _writeMetadata(
    ConfigProfileDelegate delegate,
    LaunchProfileScope scope,
    String workingDirectory, {
    List<String> additionalDirectories = const [],
  }) async {
    final metadataPath = sessionMetadataFile(
      delegate,
      scope.workspaceId,
      scope.sessionId,
      memberId: scope.memberId,
    );
    final directories = [workingDirectory, ...additionalDirectories];
    if (await delegate.trustedProjectsAlreadyCurrent(
      metadataPath,
      directories,
      defaultMetadata: defaultMetadata,
    )) {
      return;
    }
    final metadata = await delegate.metadataWithTrustedProjects(
      metadataPath: metadataPath,
      defaultMetadata: defaultMetadata,
      defaultProjectConfig: defaultProjectConfig,
      directories: directories,
    );
    await delegate.writeJsonIfChanged(metadataPath, metadata);
  }

  Map<String, String> _teamLaunchEnvironment(
    ConfigProfileDelegate delegate,
    LaunchProfileScope scope,
  ) {
    final memberDir = delegate.sessionToolDir(
      scope.workspaceId,
      scope.sessionId,
      toolId,
      memberId: scope.memberId,
    );
    return {
      configDirEnvKey: memberDir,
      sessionHomeDirEnvKey: memberDir,
      'LLM_CONFIG_PATH': delegate.layout.appFlashskyaiLlmConfigFile,
      'FLASHSKYAI_CODE_NO_FLICKER': '1',
    };
  }
}
