import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../hook_writer.dart';
import 'flashskyai_hook_contributions.dart';
import 'flashskyai_provider.dart';

/// Renders a FlashSkyAI member session home.
///
/// Host services are consumed through the injected [AgentHostEnvironment]:
/// prompt assembly, catalog read allows and workspace trust. Hook persistence
/// uses [ManagedHookProvisioner] with the package-owned [FlashskyaiHookWriter].
final class FlashskyaiSessionHomeMaterializer
    implements SessionHomeMaterializer {
  const FlashskyaiSessionHomeMaterializer({
    this.hostEnvironment = const AgentHostEnvironment.standard(),
  });

  final AgentHostEnvironment hostEnvironment;

  static const toolId = FlashskyaiProviderCapability.toolId;

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    final delegate = ctx.paths;
    final scope = ctx.scope;
    final workingDirectory = ctx.workingDirectory ?? '';
    final warnings = <SessionHomeWarning>[];

    await delegate.layout.ensureAppToolLayout(toolId);
    await _ensureSessionDefaults(
      delegate,
      scope.workspaceId,
      scope.sessionId,
      memberId: scope.memberId,
    );

    await _provisionWorkspaceTrust(
      workspaceId: scope.workspaceId,
      workingDirectory: workingDirectory,
      additionalDirectories: ctx.additionalDirectories,
    );

    if (ctx.crossMachine) {
      final copied = await _materializeLlmConfig(
        catalog: ctx.catalog,
        work: delegate,
      );
      if (!copied) {
        warnings.add(
          const SessionHomeWarning.unavailable(
            diagnosticCode: 'flashskyai_llm_config_missing',
          ),
        );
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
        model: (ctx.preset?.model.trim().isNotEmpty ?? false)
            ? ctx.preset!.model.trim()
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
    SessionHomeDelegate delegate,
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
    SessionHomeDelegate delegate,
    String memberToolDir,
  ) async {
    final file = delegate.joinWork(
      memberToolDir,
      FlashskyaiProviderCapability.metadataFileName,
    );
    final existing = await delegate.readMetadataFile(
      file,
      FlashskyaiProviderCapability.defaultMetadata,
    );
    await delegate.writeJsonIfChanged(file, {
      ...FlashskyaiProviderCapability.defaultMetadata,
      ...existing,
    });
  }

  Future<void> _provisionWorkspaceTrust({
    required String workspaceId,
    required String workingDirectory,
    List<String> additionalDirectories = const [],
  }) {
    final directories = [
      if (workingDirectory.trim().isNotEmpty) workingDirectory.trim(),
      for (final directory in additionalDirectories)
        if (directory.trim().isNotEmpty) directory.trim(),
    ];
    final hook = hostEnvironment.workspaceTrust;
    if (hook == null) {
      // The host installs this hook before any session launch. Absence means
      // a test/bare bootstrap: session metadata below still trusts the
      // directories, so skipping workspace-level pre-trust is safe.
      hostEnvironment.logger.debug(
        'FlashskyaiSessionHomeMaterializer: workspaceTrust hook not installed; '
        'skipping workspace-level pre-trust',
      );
      return Future.value();
    }
    return hook(
      toolId: toolId,
      workspaceId: workspaceId,
      directories: directories,
    );
  }

  /// Copies merged `cli-defaults/flashskyai/llm_config.json` to the work plane.
  Future<bool> _materializeLlmConfig({
    required SessionHomePaths catalog,
    required SessionHomeDelegate work,
  }) async {
    final catalogLayout = RuntimeLayout(
      teampilotRoot: catalog.basePath,
      fs: catalog.fs,
    );
    final workLayout = RuntimeLayout(teampilotRoot: work.basePath, fs: work.fs);
    final src = catalogLayout.appFlashskyaiLlmConfigFile;
    final dest = work.normalizeWork(workLayout.appFlashskyaiLlmConfigFile);
    final content = await catalog.fs.readString(src);
    if (content != null && content.trim().isNotEmpty) {
      await work.fs.ensureDir(work.workPathContext.dirname(dest));
      await work.fs.writeString(dest, content);
      return true;
    }
    final bytes = await catalog.fs.readBytes(src);
    if (bytes == null || bytes.isEmpty) return false;
    await work.fs.ensureDir(work.workPathContext.dirname(dest));
    await work.fs.writeBytes(dest, bytes);
    return true;
  }

  Future<Map<String, String>> _writeMemberProfiles({
    required SessionHomeDelegate delegate,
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
    SessionHomeDelegate delegate,
    LaunchProfileScope scope, {
    required String effortLevel,
    bool hooksAlreadyMaterialized = false,
  }) async {
    final memberToolDir = delegate.sessionToolDir(
      scope.workspaceId,
      scope.sessionId,
      toolId,
      memberId: scope.memberId,
    );
    final file = delegate.joinWork(
      memberToolDir,
      FlashskyaiProviderCapability.settingsFileName,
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
      // No-member team settings path also renders extension settings-hooks
      // through the unified writer (the old applyExtensionSettings merge was
      // removed in Task 18).
      final extensionHooks = await delegate.extensionSettingsHooks(
        memberToolDir,
        tool: toolId,
        teamId: scope.teamId,
      );
      merged = await _provisionHooks(
        delegate: delegate,
        memberToolDir: memberToolDir,
        settings: merged,
        entries: await _assembleHooks(
          member: null,
          providers: [
            if (extensionHooks.isNotEmpty)
              FlashskyaiExtensionHookProvider(settingsHooks: extensionHooks),
          ],
        ),
      );
    }
    await delegate.writeJsonIfChanged(file, merged);
  }

  Future<void> _writeMemberProfile({
    required SessionHomeDelegate delegate,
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
      final promptHub = hostEnvironment.promptHub;
      if (promptHub != null) {
        final promptContribution = await promptHub(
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
    }
    final settingsFile = delegate.joinWork(
      memberToolDir,
      FlashskyaiProviderCapability.settingsFileName,
    );
    var settings = _memberSettings(member, effortLevel: effortLevel);
    settings = MemberRoleProvision.applyTeamSessionPolicy(
      settings,
      mixed: mixed,
    );
    settings = MemberRoleProvision.applyCatalogReadAllows(
      settings,
      claudeEntries:
          hostEnvironment.catalogClaudeAllowEntries?.call() ?? const [],
    );
    settings = MemberRoleProvision.applySessionSshMcpAllows(
      settings,
      claudeEntries: SessionSshMcpPolicy.claudeAllowEntries,
    );
    if (!hooksAlreadyMaterialized) {
      // Convergence: agent-status / team-lead delegate / extension
      // settings-hooks / bus idle all enter Provider → HookAssembler as
      // neutral HookEntry values; the FlashSkyAI writer then restores bus-idle
      // entries as exit-2 command hooks.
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
      settings = await _provisionHooks(
        delegate: delegate,
        memberToolDir: memberToolDir,
        settings: settings,
        entries: await _assembleHooks(
          member: member,
          providers: [
            if (mixed) const FlashskyaiBusAwarenessHookProvider(),
            if (mixed && busIdle != null)
              FlashskyaiBusIdleHookProvider(
                endpoint: busIdle,
                memberId: member.id,
              ),
            if (agentStatus != null)
              FlashskyaiRuntimeEventHookProvider(
                endpoint: agentStatus,
                memberId: member.id,
              ),
            if (delegateCommand != null)
              FlashskyaiManagedHookProvider(
                entries: const HookSeatContextCompleter().delegateHooks(
                  commands: [delegateCommand],
                ),
                providerId: 'team-lead-delegate',
              ),
            if (extensionHooks.isNotEmpty)
              FlashskyaiExtensionHookProvider(settingsHooks: extensionHooks),
            ...resourceHookProviders.where(
              (provider) => provider.providerId != 'user-library',
            ),
            hookLibraryProvider ??
                UserHookContributionProvider(entries: userHooks),
          ],
        ),
      );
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

  Future<List<HookEntry>> _assembleHooks({
    required TeamMemberConfig? member,
    required Iterable<HookContributionProvider> providers,
  }) async {
    final assembled = await const HookSeatContextCompleter().assemble(
      cli: const AgentId('flashskyai'),
      member: member,
      providers: providers,
    );
    return assembled.entries;
  }

  Future<Map<String, Object?>> _provisionHooks({
    required SessionHomeDelegate delegate,
    required String memberToolDir,
    required Map<String, Object?> settings,
    required List<HookEntry> entries,
  }) async {
    if (entries.isEmpty) return settings;
    final hooksDir = delegate.joinWork(memberToolDir, 'hooks');
    final result =
        await ManagedHookProvisioner(
          fs: delegate.fs,
          joinWork: delegate.joinWork,
          logPrefix: '[hook-writer] flashskyai',
          logger: hostEnvironment.logger,
        ).provision(
          writer: const FlashskyaiHookWriter(),
          entries: entries,
          ctx: HookRenderContext(
            hooksDir: hooksDir,
            runner: delegate.hostEnvironmentForProvision().scriptRunner,
            glueBuilder: const GlueScriptBuilder(),
            generatedScriptDirectory: memberToolDir,
          ),
        );
    return mergeHooksInto(
      settings,
      (result.configFragments['settings.json'] as Map<String, Object?>?) ??
          const <String, Object?>{},
    );
  }

  Future<bool> _settingsAlreadyCurrent(
    SessionHomeDelegate delegate,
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
    SessionHomeDelegate delegate,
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
    SessionHomeDelegate delegate,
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
      defaultMetadata: FlashskyaiProviderCapability.defaultMetadata,
    )) {
      return;
    }
    final metadata = await delegate.metadataWithTrustedProjects(
      metadataPath: metadataPath,
      defaultMetadata: FlashskyaiProviderCapability.defaultMetadata,
      defaultProjectConfig: FlashskyaiProviderCapability.defaultProjectConfig,
      directories: directories,
    );
    await delegate.writeJsonIfChanged(metadataPath, metadata);
  }

  Map<String, String> _teamLaunchEnvironment(
    SessionHomeDelegate delegate,
    LaunchProfileScope scope,
  ) {
    final memberDir = delegate.sessionToolDir(
      scope.workspaceId,
      scope.sessionId,
      toolId,
      memberId: scope.memberId,
    );
    return {
      FlashskyaiProviderCapability.configDirEnvKey: memberDir,
      FlashskyaiProviderCapability.sessionHomeDirEnvKey: memberDir,
      'LLM_CONFIG_PATH': delegate.layout.appFlashskyaiLlmConfigFile,
      'FLASHSKYAI_CODE_NO_FLICKER': '1',
    };
  }

  static String sessionMetadataFile(
    SessionHomeDelegate delegate,
    String workspaceId,
    String sessionId, {
    String? memberId,
  }) => delegate.joinWork(
    delegate.sessionToolDir(workspaceId, sessionId, toolId, memberId: memberId),
    FlashskyaiProviderCapability.metadataFileName,
  );
}
