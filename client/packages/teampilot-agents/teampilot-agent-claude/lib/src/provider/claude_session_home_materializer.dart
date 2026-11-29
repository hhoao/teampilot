import 'dart:convert';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../hook_support.dart';
import '../team_roster_service.dart';
import 'claude_hook_contributions.dart';
import 'claude_official_provider.dart';
import 'claude_provider.dart';
import 'claude_provider_credentials_service.dart';
import 'claude_provider_settings_resolver.dart';

/// Renders a Claude member session home.
///
/// Host services are consumed through the injected [AgentHostEnvironment]:
/// prompt assembly, catalog read allows and workspace trust.
final class ClaudeSessionHomeMaterializer implements SessionHomeMaterializer {
  const ClaudeSessionHomeMaterializer({
    this.storage,
    this.catalog,
    this.hostEnvironment = const AgentHostEnvironment.standard(),
  });

  final AgentHostEnvironment hostEnvironment;

  /// Home control-plane storage; used for credential linking and as the
  /// fallback source of an [AppProviderCatalog].
  final AgentHomeStorage? storage;

  /// Provider catalog injected at registry construction.
  final AppProviderCatalog? catalog;

  static const toolId = ClaudeProviderCapability.toolId;

  AppProviderCatalog _catalogFor(SessionHomePaths catalog) {
    final injected = this.catalog;
    if (injected != null) return injected;
    final home = storage;
    if (home != null) {
      try {
        return hostEnvironment.providerCatalogForLaunch(
          storage: home,
          basePath: catalog.basePath,
          fs: catalog.fs,
        );
      } on StateError {
        // Bare bootstrap / tests that never installed the host factory.
      }
    }
    hostEnvironment.logger.warning(
      'ClaudeSessionHomeMaterializer: no AppProviderCatalog; '
      'provider settings will be skipped',
    );
    return const _EmptyAppProviderCatalog();
  }

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    final delegate = ctx.paths;
    final scope = ctx.scope;
    final workingDirectory = ctx.workingDirectory ?? '';
    final team = ctx.team;
    final simple = ctx.isSimple;
    final warnings = <SessionHomeWarning>[];
    final mixed = team?.teamMode == TeamMode.mixed;
    final sessionId = scope.sessionId;
    final stepSw = simple ? (Stopwatch()..start()) : null;
    final providerCatalog = _catalogFor(ctx.catalog);
    if (simple) {
      hostEnvironment.logger.debug(
        '[session-lifecycle] contributeLaunch start session=$sessionId '
        'cli=claude',
      );
    }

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

    ClaudeLaunchExtras? claude;
    if (team != null) {
      final resolver = ClaudeProviderSettingsResolver(catalog: providerCatalog);
      final globalPresets = await _loadGlobalPresets(ctx.catalog);
      claude = await resolveLaunchExtras(
        team: team,
        launchResolvedMembers: ctx.members,
        launchedMember: ctx.member,
        resolver: resolver,
        globalPresets: globalPresets,
      );
      final launched = ctx.member;
      if (launched != null &&
          launched.isValid &&
          launched.provider.trim().isNotEmpty) {
        final memberSettings = claude.settingsByMember[launched.id];
        final env = memberSettings?['env'];
        final hasProviderEnv =
            env is Map &&
            env.keys.any((key) => key.toString().startsWith('ANTHROPIC_'));
        if (!hasProviderEnv) {
          warnings.add(
            SessionHomeWarning.providerMissing(
              diagnosticCode: 'claude_provider_missing:${launched.id}',
            ),
          );
        }
      }
    } else if (simple) {
      final member =
          ctx.member ??
          (throw StateError('Simple launch requires plan.member'));
      final resolver = ClaudeProviderSettingsResolver(catalog: providerCatalog);
      var providerId = member.provider.trim();
      // Expert packs / empty presets often omit provider. Without a fallback,
      // official OAuth credentials are never linked into CLAUDE_CONFIG_DIR and
      // resume shows the login screen.
      if (providerId.isEmpty) {
        providerId =
            (await _resolveDefaultClaudeProviderId(providerCatalog)) ?? '';
      }
      final settings = await resolver.resolve(
        providerId.isNotEmpty ? providerId : null,
      );
      final resolvedProviderId = providerId.isNotEmpty ? providerId : null;
      if (stepSw != null) {
        _logContributeLaunchStep(
          hostEnvironment.logger,
          stepSw,
          'resolveProviderSettings',
          sessionId,
          extra: 'providerId=${resolvedProviderId ?? ''}',
        );
      }
      claude = ClaudeLaunchExtras(
        settings: settings,
        providerId: resolvedProviderId,
        settingsByMember: settings == null ? const {} : {member.id: settings},
      );
    } else {
      claude = const ClaudeLaunchExtras();
    }

    await _writeMetadata(
      delegate,
      scope,
      workingDirectory,
      additionalDirectories: ctx.additionalDirectories,
    );
    if (stepSw != null) {
      _logContributeLaunchStep(
        hostEnvironment.logger,
        stepSw,
        'writeMetadata',
        sessionId,
      );
    }
    final effortLevel = _resolveClaudeEffort(
      team: team,
      member: ctx.member,
      model: ctx.member?.model ?? '',
      profileEffort: ctx.member?.effort ?? '',
    );
    final teammateMode = resolveTeammateMode(
      team,
      mixed: mixed,
      simple: simple,
    );
    await _writeSettings(
      delegate,
      scope,
      claude.settings,
      effortLevel: effortLevel,
      teammateMode: teammateMode,
      mixed: mixed,
      simple: simple,
    );
    if (stepSw != null) {
      _logContributeLaunchStep(
        hostEnvironment.logger,
        stepSw,
        'writeSettings',
        sessionId,
      );
    }
    final appendPromptEnv = await _writeMemberProfiles(
      delegate: delegate,
      scope: scope,
      team: team,
      members: ctx.members,
      launchedMember: ctx.member,
      providerSettings: claude.settings,
      providerSettingsByMember: claude.settingsByMember,
      forceTeamLeadDelegateMode: team?.forceTeamLeadDelegateMode ?? false,
      mixed: mixed,
      simple: simple,
      busIdle: ctx.busIdle,
      agentStatus: ctx.agentStatus,
      userHooks: ctx.hooks,
      hookLibraryProvider: ctx.hookLibraryProvider,
      resourceHookProviders: ctx.resourceProviders.hooks,
      promptAlreadyMaterialized: ctx.promptAlreadyMaterialized,
      hooksAlreadyMaterialized: ctx.hooksAlreadyMaterialized,
    );
    if (stepSw != null) {
      _logContributeLaunchStep(
        hostEnvironment.logger,
        stepSw,
        'writeMemberProfiles',
        sessionId,
      );
    }

    // Credential linking is best-effort — failures must not prevent the
    // environment from being built. When the provider-level symlink already
    // exists (the common case when multiple members launch concurrently),
    // ensureLinked is a no-op thanks to its readSymlinkTarget guard.
    try {
      await _maybeLinkOfficialCredentials(
        delegate: delegate,
        catalog: ctx.catalog,
        providerCatalog: providerCatalog,
        crossMachine: ctx.crossMachine,
        scope: scope,
        claude: claude,
        launchedMember: ctx.member,
        warnings: warnings,
      );
    } on Object catch (e) {
      warnings.add(
        SessionHomeWarning.unavailable(
          diagnosticCode: 'claude_credentials_link_error: $e',
        ),
      );
    }
    if (stepSw != null) {
      _logContributeLaunchStep(
        hostEnvironment.logger,
        stepSw,
        'linkOfficialCredentials',
        sessionId,
        extra: 'warnings=${warnings.length}',
      );
    }

    if (!mixed && !simple) {
      await _writeRoster(
        delegate: delegate,
        scope: scope,
        members: ctx.members,
        workingDirectory: workingDirectory,
        description: team?.description ?? '',
        leadSessionId: ctx.leadSessionId,
        teammateMode: teammateMode,
      );
    }

    final member = ctx.member;
    final environment = <String, String>{
      'CLAUDE_CONFIG_DIR': delegate.sessionToolDir(
        scope.workspaceId,
        scope.sessionId,
        toolId,
        memberId: scope.memberId,
      ),
      if (member != null && member.isValid)
        ClaudeProviderCapability.settingsFileEnvKey: sessionMemberSettingsFile(
          delegate,
          scope.workspaceId,
          scope.sessionId,
          member,
          memberId: scope.memberId,
        ),
      if (!mixed && !simple) 'CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS': '1',
      if (mixed && member != null && member.isValid)
        MemberRoleProvision.mixedAcpDisallowedToolsEnvKey:
            MemberRoleProvision.disallowedToolsForMixedClaude(
              isLead: TeamMemberNaming.isTeamLead(member),
            ).join(','),
      'CLAUDE_CODE_NO_FLICKER': '1',
      'MCP_TOOL_TIMEOUT': '${ClaudeProviderCapability.busToolTimeoutMs}',
    };
    environment.addAll(appendPromptEnv);

    if (stepSw != null) {
      stepSw.stop();
      hostEnvironment.logger.debug(
        '[session-lifecycle] contributeLaunch done session=$sessionId '
        'cli=claude',
      );
    }

    return SessionHomeContribution(
      environment: environment,
      warnings: warnings,
    );
  }

  static String sessionMetadataFile(
    SessionHomeDelegate delegate,
    String workspaceId,
    String sessionId, {
    String? memberId,
  }) => delegate.joinWork(
    delegate.sessionToolDir(workspaceId, sessionId, toolId, memberId: memberId),
    ClaudeProviderCapability.metadataFileName,
  );

  static String sessionMemberSettingsFile(
    SessionHomeDelegate delegate,
    String workspaceId,
    String sessionId,
    TeamMemberConfig member, {
    String? memberId,
  }) => delegate.joinWork(
    delegate.sessionToolDir(workspaceId, sessionId, toolId, memberId: memberId),
    'settings',
    '${ClaudeTeamRosterService.safeClaudePathSegment(member.id)}.json',
  );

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
      ClaudeProviderCapability.metadataFileName,
    );
    final existing = await delegate.readMetadataFile(
      file,
      ClaudeProviderCapability.defaultMetadata,
    );
    await delegate.writeJsonIfChanged(file, {
      ...ClaudeProviderCapability.defaultMetadata,
      ...existing,
    });
  }

  Future<void> _writeRoster({
    required SessionHomeDelegate delegate,
    required LaunchProfileScope scope,
    required List<TeamMemberConfig> members,
    required String workingDirectory,
    required String description,
    required String teammateMode,
    String? leadSessionId,
  }) async {
    final claudeDir = delegate.sessionToolDir(
      scope.workspaceId,
      scope.sessionId,
      toolId,
      memberId: scope.memberId,
    );
    final rosterDir = delegate.joinWork(
      claudeDir,
      'teams',
      ClaudeTeamRosterService.safeClaudePathSegment(scope.cliTeamName),
    );
    final rosterPath = delegate.joinWork(rosterDir, 'config.json');

    final cwd = ClaudeTeamRosterService.resolveWorkingDirectory(
      workingDirectory: workingDirectory,
      fallback: '',
    );

    Map<String, Object?>? existing;
    if ((await delegate.fs.stat(rosterPath)).exists) {
      final raw = await delegate.fs.readString(rosterPath);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          existing = Map<String, Object?>.from(
            decoded.map((k, v) => MapEntry(k.toString(), v)),
          );
        }
      }
    }

    final rosterService = ClaudeTeamRosterService(fs: delegate.fs);
    final config = rosterService.mergeConfig(
      cliTeamName: scope.cliTeamName,
      members: members,
      cwd: cwd,
      teammateMode: teammateMode,
      description: description,
      leadSessionId: leadSessionId,
      existing: existing,
    );

    await delegate.fs.atomicWrite(
      rosterPath,
      const JsonEncoder.withIndent('  ').convert(config),
    );
    await rosterService.ensureInboxes(rosterDir: rosterDir, members: members);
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
        'ClaudeSessionHomeMaterializer: workspaceTrust hook not installed; '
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

  Future<ClaudeLaunchExtras> resolveLaunchExtras({
    required TeamProfile team,
    required List<TeamMemberConfig> launchResolvedMembers,
    required TeamMemberConfig? launchedMember,
    required ClaudeProviderSettingsResolver resolver,
    List<CliPreset> globalPresets = const [],
  }) async {
    final normalized = team.normalizedLaunchConfig();
    final settings = await resolver.resolveTeamClaudeSettings(
      normalized,
      globalPresets: globalPresets,
    );
    final providerId = await resolver.resolveProviderId(
      normalized,
      globalPresets: globalPresets,
    );
    final settingsByMember = await _loadMemberProviderSettings(
      resolver: resolver,
      team: normalized,
      launchResolvedMembers: launchResolvedMembers,
      launchedMember: launchedMember,
      teamClaudeSettings: settings,
      globalPresets: globalPresets,
    );
    return ClaudeLaunchExtras(
      settings: settings,
      providerId: providerId,
      settingsByMember: settingsByMember,
    );
  }

  /// Default Claude provider when Simple launch has none pinned.
  ///
  /// Prefer an Anthropic official provider (official category) so OAuth
  /// credentials can be linked; sole-provider fallback last.
  Future<String?> _resolveDefaultClaudeProviderId(
    AppProviderCatalog providerCatalog,
  ) async {
    final providers = await providerCatalog.loadProviders(
      const AgentId('claude'),
    );
    if (providers.isEmpty) return null;
    if (providers.length == 1) return providers.first.id;

    for (final provider in providers) {
      if (isOfficialClaudeProvider(provider)) return provider.id;
    }
    return null;
  }

  Future<void> _maybeLinkOfficialCredentials({
    required SessionHomeDelegate delegate,
    required SessionHomePaths catalog,
    required AppProviderCatalog providerCatalog,
    required bool crossMachine,
    required LaunchProfileScope scope,
    required ClaudeLaunchExtras? claude,
    required TeamMemberConfig? launchedMember,
    required List<SessionHomeWarning> warnings,
  }) async {
    var providerId = _credentialProviderId(claude, launchedMember);
    if (providerId.isEmpty) {
      providerId =
          (await _resolveDefaultClaudeProviderId(providerCatalog)) ?? '';
    }
    if (providerId.isEmpty) return;

    final settings = _credentialSettings(claude, launchedMember);
    // Null settings = no third-party env → official login still needs a link.
    if (settings != null && !isOfficialClaudeSettings(settings)) return;

    final sessionClaudeDir = delegate.sessionToolDir(
      scope.workspaceId,
      scope.sessionId,
      toolId,
      memberId: scope.memberId,
    );
    await _linkOfficialClaudeCredentials(
      delegate: delegate,
      catalog: catalog,
      providerCatalog: providerCatalog,
      crossMachine: crossMachine,
      sessionClaudeDir: sessionClaudeDir,
      providerId: providerId,
      warnings: warnings,
    );
  }

  Future<void> _linkOfficialClaudeCredentials({
    required SessionHomeDelegate delegate,
    required SessionHomePaths catalog,
    required AppProviderCatalog providerCatalog,
    required bool crossMachine,
    required String sessionClaudeDir,
    required String providerId,
    required List<SessionHomeWarning> warnings,
  }) async {
    final binding = await _resolveClaudeCredentialBinding(
      providerId,
      providerCatalog,
    );
    if (crossMachine) {
      final copied = await _materializeClaudeCredential(
        catalog: catalog,
        work: delegate,
        providerId: providerId,
        binding: binding,
      );
      if (!copied) {
        warnings.add(
          const SessionHomeWarning.credentialsMissing(
            diagnosticCode: 'claude_credentials_missing',
          ),
        );
        return;
      }
    }

    final credentials = ClaudeProviderCredentialsService(
      storage: _requireStorage(),
      fs: delegate.fs,
      basePath: delegate.basePath,
      resolveHomeDirectory: () => delegate.home,
    );
    final link = await credentials.ensureLinked(
      sessionClaudeDir,
      providerId,
      binding: crossMachine ? CredentialBindingKind.isolated : binding,
      homeDirectory: delegate.home,
    );
    if (link == CredentialLinkResult.missing) {
      warnings.add(
        const SessionHomeWarning.credentialsMissing(
          diagnosticCode: 'claude_credentials_missing',
        ),
      );
    }
  }

  /// Copies the control-plane credential artifact to the work machine.
  Future<bool> _materializeClaudeCredential({
    required SessionHomePaths catalog,
    required SessionHomeDelegate work,
    required String providerId,
    required CredentialBindingKind binding,
  }) async {
    final home = _requireStorage();
    final catalogSvc = ClaudeProviderCredentialsService(
      storage: home,
      fs: catalog.fs,
      basePath: catalog.basePath,
      resolveHomeDirectory: () => catalog.home,
    );
    final workSvc = ClaudeProviderCredentialsService(
      storage: home,
      fs: work.fs,
      basePath: work.basePath,
      resolveHomeDirectory: () => work.home,
    );
    final src = catalogSvc.effectiveCredentialPath(
      providerId,
      binding: binding,
      homeDirectory: catalog.home,
    );
    final bytes = await catalog.fs.readBytes(src);
    if (bytes == null || bytes.isEmpty) return false;

    final dest = workSvc.credentialPath(providerId);
    await work.fs.ensureDir(work.fs.pathContext.dirname(dest));
    await work.fs.writeBytes(dest, bytes);
    return true;
  }

  /// Official credential linking follows the launched member's provider in
  /// mixed teams (per-member presets), not only the team-level Claude binding.
  static String _credentialProviderId(
    ClaudeLaunchExtras? claude,
    TeamMemberConfig? launchedMember,
  ) {
    if (launchedMember != null && launchedMember.isValid) {
      final fromMember = launchedMember.provider.trim();
      if (fromMember.isNotEmpty) return fromMember;
    }
    return claude?.providerId?.trim() ?? '';
  }

  static Map<String, Object?>? _credentialSettings(
    ClaudeLaunchExtras? claude,
    TeamMemberConfig? launchedMember,
  ) {
    if (launchedMember != null && launchedMember.isValid) {
      // Mixed seats must not inherit team-level third-party env; that
      // would skip official OAuth linking for a member on Official.
      return claude?.settingsByMember[launchedMember.id];
    }
    return claude?.settings;
  }

  Future<CredentialBindingKind> _resolveClaudeCredentialBinding(
    String providerId,
    AppProviderCatalog providerCatalog,
  ) async {
    final providers = await providerCatalog.loadProviders(
      const AgentId('claude'),
    );
    final provider = providers.where((p) => p.id == providerId).firstOrNull;
    if (provider == null) return CredentialBindingKind.linked;
    return resolveCredentialBinding(provider);
  }

  AgentHomeStorage _requireStorage() {
    final home = storage;
    if (home == null) {
      throw StateError(
        'ClaudeSessionHomeMaterializer was constructed without storage; '
        'credential linking requires the registry storage.',
      );
    }
    return home;
  }

  Future<void> _writeSettings(
    SessionHomeDelegate delegate,
    LaunchProfileScope scope,
    Map<String, Object?>? providerSettings, {
    required String effortLevel,
    required String teammateMode,
    required bool mixed,
    bool simple = false,
  }) async {
    final memberToolDir = delegate.sessionToolDir(
      scope.workspaceId,
      scope.sessionId,
      toolId,
      memberId: scope.memberId,
    );
    final file = delegate.joinWork(memberToolDir, 'settings.json');
    final settings = _teamSettings(
      providerSettings,
      effortLevel: effortLevel,
      teammateMode: teammateMode,
      mixed: mixed,
      simple: simple,
    );
    await delegate.writeSettingsFile(
      file,
      settings,
      memberToolDir: memberToolDir,
      tool: toolId,
      teamId: simple ? null : scope.teamId,
      workspaceId: simple ? scope.workspaceId : null,
    );
    await _approveProviderApiKeyInMetadata(
      delegate,
      memberToolDir,
      providerSettings,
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
    final metadata = await delegate.metadataWithTrustedProjects(
      metadataPath: metadataPath,
      defaultMetadata: ClaudeProviderCapability.defaultMetadata,
      defaultProjectConfig: ClaudeProviderCapability.defaultProjectConfig,
      directories: [workingDirectory, ...additionalDirectories],
    );
    await delegate.fs.atomicWrite(
      metadataPath,
      const JsonEncoder.withIndent('  ').convert(metadata),
    );
  }

  Future<Map<String, String>> _writeMemberProfiles({
    required SessionHomeDelegate delegate,
    required LaunchProfileScope scope,
    required TeamProfile? team,
    required List<TeamMemberConfig> members,
    required TeamMemberConfig? launchedMember,
    required Map<String, Object?>? providerSettings,
    required Map<String, Map<String, Object?>> providerSettingsByMember,
    required bool forceTeamLeadDelegateMode,
    required bool mixed,
    bool simple = false,
    MemberBusIdleEndpoint? busIdle,
    MemberAgentStatusEndpoint? agentStatus,
    List<HookEntry> userHooks = const [],
    HookContributionProvider? hookLibraryProvider,
    Iterable<HookContributionProvider> resourceHookProviders = const [],
    bool promptAlreadyMaterialized = false,
    bool hooksAlreadyMaterialized = false,
  }) async {
    final selected = launchedMember;
    final uniqueMembers = <String, TeamMemberConfig>{};
    if (!mixed) {
      for (final member in members.where((member) => member.isValid)) {
        uniqueMembers[member.id] = member;
      }
    }
    if (selected != null && selected.isValid) {
      uniqueMembers[selected.id] = selected;
    }

    final appendPromptEnv = <String, String>{};
    for (final member in uniqueMembers.values) {
      await _writeMemberProfile(
        delegate: delegate,
        scope: scope,
        team: team,
        member: member,
        launchedMember: selected,
        appendPromptEnv: appendPromptEnv,
        providerSettings:
            providerSettingsByMember[member.id] ?? providerSettings,
        forceTeamLeadDelegateMode: forceTeamLeadDelegateMode,
        mixed: mixed,
        simple: simple,
        busIdle: busIdle,
        agentStatus: agentStatus,
        userHooks: userHooks,
        hookLibraryProvider: hookLibraryProvider,
        resourceHookProviders: resourceHookProviders,
        promptAlreadyMaterialized: promptAlreadyMaterialized,
        hooksAlreadyMaterialized: hooksAlreadyMaterialized,
      );
    }
    return appendPromptEnv;
  }

  Future<void> _writeMemberProfile({
    required SessionHomeDelegate delegate,
    required LaunchProfileScope scope,
    required TeamProfile? team,
    required TeamMemberConfig member,
    required TeamMemberConfig? launchedMember,
    required Map<String, String> appendPromptEnv,
    required Map<String, Object?>? providerSettings,
    required bool forceTeamLeadDelegateMode,
    required bool mixed,
    bool simple = false,
    MemberBusIdleEndpoint? busIdle,
    MemberAgentStatusEndpoint? agentStatus,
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
      memberId: mixed
          ? ClaudeTeamRosterService.safeClaudePathSegment(member.id)
          : null,
    );
    final isLead = TeamMemberNaming.isTeamLead(member);
    if (!promptAlreadyMaterialized) {
      final promptHub = hostEnvironment.promptHub;
      if (promptHub != null) {
        final promptContribution = await promptHub(
          cli: const AgentId('claude'),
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
    final file = sessionMemberSettingsFile(
      delegate,
      scope.workspaceId,
      scope.sessionId,
      member,
      memberId: mixed
          ? ClaudeTeamRosterService.safeClaudePathSegment(member.id)
          : null,
    );
    final effortLevel = _resolveClaudeEffort(
      team: team,
      member: member,
      model: member.model,
    );
    var settings = _memberSettings(
      providerSettings,
      member,
      effortLevel: effortLevel,
      team: team,
      mixed: mixed,
      simple: simple,
    );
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
      // Convergence: internal managed hooks (agent-status / bus idle /
      // team-lead delegate / extension settings-hook) are assembled into
      // HookEntry values and rendered by the unified writer together with
      // userHooks.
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
      // Priority (mergeHooksInto dedups by (event, url|command), first wins):
      // managed → delegate → extension → user. Before Task 18 convergence
      // delegate appended at the tail and extensions were prepended at write
      // time; moving both forward preserves their "win" semantics (the two
      // sources never emitted colliding commands; see task-18-report.md).
      final hookProviders = <HookContributionProvider>[
        if (mixed) const ClaudeBusAwarenessHookProvider(),
        if (mixed && busIdle != null)
          ClaudeBusIdleHookProvider(endpoint: busIdle, memberId: member.id),
        if (agentStatus != null)
          ClaudeRuntimeEventHookProvider(
            endpoint: agentStatus,
            memberId: member.id,
          ),
        if (delegateCommand != null)
          ClaudeManagedHookProvider(
            entries: completer.delegateHooks(commands: [delegateCommand]),
            providerId: 'team-lead-delegate',
          ),
        if (extensionHooks.isNotEmpty)
          ClaudeExtensionHookProvider(settingsHooks: extensionHooks),
        ...resourceHookProviders.where(
          (provider) => provider.providerId != 'user-library',
        ),
        hookLibraryProvider ?? UserHookContributionProvider(entries: userHooks),
      ];
      final assembledHooks = await completer.assemble(
        cli: const AgentId('claude'),
        member: member,
        providers: hookProviders,
      );
      final entries = assembledHooks.entries;
      if (entries.isNotEmpty) {
        final hooksDir = delegate.joinWork(memberToolDir, 'hooks');
        final result =
            await ManagedHookProvisioner(
              fs: delegate.fs,
              joinWork: delegate.joinWork,
              logPrefix: '[hook-writer] claude',
              logger: hostEnvironment.logger,
            ).provision(
              writer: const ClaudeFamilyHookWriter(
                hookSupport: claudeHookSupport,
              ),
              entries: entries,
              ctx: HookRenderContext(
                hooksDir: hooksDir,
                runner: delegate.hostEnvironmentForProvision().scriptRunner,
                glueBuilder: const GlueScriptBuilder(),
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
      file,
      settings,
      memberToolDir: memberToolDir,
      tool: toolId,
      teamId: simple ? null : scope.teamId,
      workspaceId: simple ? scope.workspaceId : null,
    );
    await _approveProviderApiKeyInMetadata(
      delegate,
      memberToolDir,
      providerSettings,
    );
  }

  Future<Map<String, Map<String, Object?>>> _loadMemberProviderSettings({
    required ClaudeProviderSettingsResolver resolver,
    required TeamProfile team,
    required List<TeamMemberConfig> launchResolvedMembers,
    TeamMemberConfig? launchedMember,
    required Map<String, Object?>? teamClaudeSettings,
    List<CliPreset> globalPresets = const [],
  }) async {
    final members = <String, TeamMemberConfig>{};
    for (final member in launchResolvedMembers) {
      if (!member.isValid) continue;
      members[member.id] = member;
    }
    // Mixed callers may pass only the launched seat via `member`; keep it in
    // the settings map so official OAuth linking does not fall back to the
    // team-level (possibly third-party) provider settings.
    if (launchedMember != null && launchedMember.isValid) {
      members[launchedMember.id] = launchedMember;
    }

    final settingsByMember = <String, Map<String, Object?>>{};
    for (final member in members.values) {
      final settings = await resolver.resolveMemberClaudeSettings(
        team: team,
        member: member,
        teamClaudeSettings: teamClaudeSettings,
        globalPresets: globalPresets,
      );
      if (settings != null) {
        settingsByMember[member.id] = settings;
      }
    }
    return settingsByMember;
  }

  Future<List<CliPreset>> _loadGlobalPresets(SessionHomePaths catalog) async {
    final presetsPath = catalog.pathContext.join(
      catalog.basePath,
      'cli-presets.json',
    );
    try {
      if (!(await catalog.fs.stat(presetsPath)).exists) return const [];
      final raw = await catalog.fs.readString(presetsPath);
      if (raw == null) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, Object?>>()
          .map((e) => CliPreset.fromJson(e))
          .toList(growable: false);
    } on Object catch (e) {
      hostEnvironment.logger.warning('[cli-presets] load failed: $e');
      return const [];
    }
  }

  static Map<String, Object?> _teamSettings(
    Map<String, Object?>? providerSettings, {
    required String effortLevel,
    required String teammateMode,
    required bool mixed,
    bool simple = false,
  }) {
    final settings = <String, Object?>{
      if (providerSettings != null) ...providerSettings,
    };
    final env = <String, Object?>{};
    final existingEnv = settings['env'];
    if (existingEnv is Map) {
      for (final entry in existingEnv.entries) {
        final key = entry.key;
        if (key is String) {
          env[key] = entry.value;
        }
      }
    }
    if (mixed || simple) {
      env.remove('CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS');
    } else {
      env['CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS'] = '1';
    }
    env['CLAUDE_CODE_NO_FLICKER'] = '1';
    env.putIfAbsent('CCGUI_CLI_LOGIN_AUTHORIZED', () => '1');
    env.putIfAbsent('CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC', () => '1');
    settings['env'] = env;
    settings['effortLevel'] = effortLevel;
    settings['skipDangerousModePermissionPrompt'] = true;
    if (mixed || simple) {
      settings.remove('teammateMode');
    } else {
      settings['teammateMode'] = teammateMode;
    }
    return settings;
  }

  static String _resolveClaudeEffort({
    required TeamProfile? team,
    required TeamMemberConfig? member,
    required String model,
    String? profileEffort,
  }) {
    if (profileEffort != null && profileEffort.trim().isNotEmpty) {
      return profileEffort.trim();
    }
    const capability = ClaudeProviderCapability();
    return resolveLaunchEffort(
      capability: capability,
      cli: const AgentId('claude'),
      context: EffortResolveContext(team: team, member: member, model: model),
    );
  }

  /// TeamPilot launches one Claude PTY per roster pod. `in-process` tells the
  /// lead to spawn teammates inside its own process instead of inbox dispatch
  /// to the external `developer-0` shells.
  static String resolveTeammateMode(
    TeamProfile? team, {
    required bool mixed,
    required bool simple,
  }) {
    if (mixed || simple) {
      return team?.claudeTeammateMode ?? 'in-process';
    }
    final configured = team?.claudeTeammateMode ?? 'in-process';
    // TeamPilot launches one external PTY per pod. `in-process` / `tmux` route
    // SendMessage through pane backends that do not exist here; `auto` falls
    // back to TeammateMailbox (`inboxes/<pod>.json`) for external teammates.
    if (configured == 'in-process') return 'auto';
    return configured;
  }

  static Map<String, Object?> _memberSettings(
    Map<String, Object?>? providerSettings,
    TeamMemberConfig member, {
    required String effortLevel,
    TeamProfile? team,
    required bool mixed,
    bool simple = false,
  }) {
    final settings = _teamSettings(
      providerSettings,
      effortLevel: effortLevel,
      teammateMode: resolveTeammateMode(team, mixed: mixed, simple: simple),
      mixed: mixed,
      simple: simple,
    );
    final model = member.model.trim();
    if (model.isNotEmpty) {
      final env = Map<String, Object?>.from(settings['env'] as Map);
      // The provider may pin a distinct background (haiku-tier) model; keep it
      // even when the member overrides the main model, so "big main + cheap
      // background" survives. Otherwise all tiers collapse to the member model.
      final providerMain = (env['ANTHROPIC_MODEL'] as String?)?.trim() ?? '';
      final providerHaiku =
          (env['ANTHROPIC_DEFAULT_HAIKU_MODEL'] as String?)?.trim() ?? '';
      final background =
          (providerHaiku.isNotEmpty && providerHaiku != providerMain)
          ? providerHaiku
          : model;
      env['ANTHROPIC_MODEL'] = model;
      env['ANTHROPIC_DEFAULT_SONNET_MODEL'] = model;
      env['ANTHROPIC_DEFAULT_OPUS_MODEL'] = model;
      env['ANTHROPIC_DEFAULT_HAIKU_MODEL'] = background;
      settings['env'] = env;
    }
    return settings;
  }

  static String _apiKeyFromClaudeProviderSettings(
    Map<String, Object?>? providerSettings,
  ) {
    if (providerSettings == null) return '';
    final env = providerSettings['env'];
    if (env is! Map) return '';
    for (final key in ['ANTHROPIC_API_KEY', 'ANTHROPIC_AUTH_TOKEN']) {
      final value = env[key]?.toString().trim() ?? '';
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  /// Pre-approves third-party provider keys so Claude Code skips the
  /// "Detected a custom API key" interactive gate at first launch.
  Future<void> _approveProviderApiKeyInMetadata(
    SessionHomeDelegate delegate,
    String memberToolDir,
    Map<String, Object?>? providerSettings,
  ) async {
    final apiKey = _apiKeyFromClaudeProviderSettings(providerSettings);
    if (apiKey.isEmpty) return;

    final metadataPath = delegate.joinWork(
      memberToolDir,
      ClaudeProviderCapability.metadataFileName,
    );
    final existing = await delegate.readMetadataFile(
      metadataPath,
      ClaudeProviderCapability.defaultMetadata,
    );
    final merged = ClaudeProviderCapability.mergeApprovedCustomApiKeyMetadata(
      existing,
      apiKey,
    );
    await delegate.writeJsonIfChanged(metadataPath, merged);
  }

  /// Explicit `credentialBinding` config wins; otherwise the Claude
  /// capability's default binding (official → linked) decides.
  static CredentialBindingKind resolveCredentialBinding(
    AppProviderConfig provider,
  ) {
    final raw = provider.config[credentialBindingConfigKey];
    if (raw != null) return CredentialBindingKind.parse(raw);
    return const ClaudeProviderCapability().defaultBinding(provider);
  }
}

class ClaudeLaunchExtras {
  const ClaudeLaunchExtras({
    this.settings,
    this.providerId,
    this.settingsByMember = const {},
  });

  final Map<String, Object?>? settings;
  final String? providerId;
  final Map<String, Map<String, Object?>> settingsByMember;
}

/// Safe empty catalog for bare bootstraps: no providers, nothing persisted.
final class _EmptyAppProviderCatalog implements AppProviderCatalog {
  const _EmptyAppProviderCatalog();

  @override
  Future<List<AppProviderConfig>> loadProviders(AgentId cli) async => const [];

  @override
  Future<AppProviderConfig?> findById(AgentId cli, String providerId) async =>
      null;

  @override
  Future<void> saveProviders(
    AgentId cli,
    List<AppProviderConfig> providers,
  ) async {}
}

void _logContributeLaunchStep(
  AgentLogger logger,
  Stopwatch sw,
  String step,
  String sessionId, {
  String? extra,
}) {
  final elapsedMs = sw.elapsedMilliseconds;
  sw
    ..stop()
    ..reset()
    ..start();
  final suffix = extra == null ? '' : ' $extra';
  logger.debug(
    '[session-lifecycle] contributeLaunch step=$step '
    'elapsedMs=$elapsedMs session=$sessionId cli=claude$suffix',
  );
}
