import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../../../../repositories/cli_presets_repository.dart';
import '../../../../utils/logging/logger.dart';
import '../../../catalog/catalog_mcp_policy.dart';
import '../../../io/filesystem.dart';
import '../../../provider/cross_machine_credential_bridge.dart';
import '../../../provider/credential_binding.dart';
import '../../../provider/provider_catalog_access.dart';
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
import '../../../../l10n/l10n_extensions.dart';
import '../../registry/prompt/prompt_hub_service.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';


/// Claude's live catalog: API-key rows use the `/models` cache, linked
/// accounts use the OAuth token; the static package catalog is the fallback.
final class ClaudeCatalogSource implements ModelCatalogSource {
  const ClaudeCatalogSource(this._modelsService);

  final AgentApiModelCatalog? _modelsService;

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) {
    // Account (linked OAuth) rows can list their models too; the live cache
    // only exists after refreshModelCatalog read a usable token.
    final canUseLive =
        provider != null &&
        (provider.apiKey.trim().isNotEmpty ||
            isOfficialClaudeProvider(provider));
    final live = canUseLive
        ? _modelsService?.modelIdsFor(providerId: provider.id) ?? const []
        : const <String>[];
    if (live.isNotEmpty) return live;
    return ClaudeModelCatalog.knownModelsForProviderId(
      providerId,
      provider: provider,
    );
  }
}

/// Host side of the Claude provider: live import, live catalogs, credential
/// actions, the provider form fields, and session-home materialization.
final class ClaudeProviderHost extends ClaudeProviderCapability
    implements SessionHomeMaterializer {
  ClaudeProviderHost({
    AgentApiModelCatalog? modelsService,
    ClaudeProviderCredentialsService? credentials,
    this.storage,
  }) : _modelsService = modelsService,
       _credentials = credentials;

  final AgentApiModelCatalog? _modelsService;
  final ClaudeProviderCredentialsService? _credentials;

  /// Home control-plane storage injected at registry construction; used to
  /// resolve the user home directory for credential actions. Null only for
  /// `const`-constructed capabilities outside the registry (tests).
  final HomeStorage? storage;

  static const toolId = ClaudeProviderCapability.toolId;
  static const metadataFileName = ClaudeProviderCapability.metadataFileName;
  static const settingsFileEnvKey = ClaudeProviderCapability.settingsFileEnvKey;
  static const busToolTimeoutMs = ClaudeProviderCapability.busToolTimeoutMs;
  static const defaultMetadata = ClaudeProviderCapability.defaultMetadata;
  static const defaultProjectConfig =
      ClaudeProviderCapability.defaultProjectConfig;

  ClaudeProviderCredentialsService? get _service => _credentials;

  @override
  Future<ProviderCatalogSnapshot> loadFromLiveSources(
    ProviderCatalogLoadContext context,
  ) => ClaudeLiveImport.loadSnapshot(context);

  @override
  List<ModelCatalogSource> get catalogSources => [
    ClaudeCatalogSource(_modelsService),
  ];

  @override
  Listenable get catalogUpdates =>
      _modelsService?.catalogUpdates ?? _noopCatalogUpdates;

  @override
  Future<void> refreshModelCatalog({
    required String providerId,
    AppProviderConfig? provider,
    String? executable,
    bool forceRefresh = false,
  }) async {
    final service = _modelsService;
    if (service == null || provider == null) return Future.value();
    var accessToken = '';
    if (provider.apiKey.trim().isEmpty && isOfficialClaudeProvider(provider)) {
      // Subscription rows only expose models through the OAuth token.
      accessToken =
          await _service?.readAccessToken(
            providerId,
            binding: resolveCredentialBinding(provider),
          ) ??
          '';
      if (accessToken.isEmpty) return;
    }
    await service.ensureLoaded(
      providerId: providerId,
      provider: provider,
      accessToken: accessToken,
      forceRefresh: forceRefresh,
    );
  }

  @override
  Future<CredentialProbe> probe(AppProviderConfig provider) async {
    final service = _service;
    if (service == null) {
      return CredentialProbe(
        providerId: provider.id,
        status: CredentialStatus.missing,
        credentialPath: '',
      );
    }
    final binding = resolveCredentialBinding(provider);
    return service.probe(
      provider.id,
      binding: binding,
      homeDirectory: _resolveHomeDirectory(),
    );
  }

  String _resolveHomeDirectory() {
    final home = storage?.home.trim() ?? '';
    return home;
  }

  @override
  Future<CredentialActionResult> execute({
    required String providerId,
    required ProviderCredentialActionKind kind,
    ProviderCredentialActionInput input = const ProviderCredentialActionInput(),
  }) async {
    final service = _service;
    if (service == null) return CredentialActionResult.serviceUnavailable();
    final provider = input.provider;
    final binding = provider == null
        ? CredentialBindingKind.linked
        : resolveCredentialBinding(provider);
    final home = input.homeDirectory?.trim().isNotEmpty == true
        ? input.homeDirectory!.trim()
        : _resolveHomeDirectory();
    return switch (kind) {
      ProviderCredentialActionKind.login => service.runAuthLogin(
        providerId,
        binding: binding,
        homeDirectory: home,
      ),
      ProviderCredentialActionKind.importGlobal => service.importFromGlobal(
        providerId,
        homeDirectory: home,
        replace: input.replace,
        binding: binding,
      ),
      ProviderCredentialActionKind.importFile => service.importFromFile(
        providerId,
        input.pickedPath?.trim() ?? '',
        replace: input.replace,
      ),
      ProviderCredentialActionKind.importDirectory =>
        CredentialActionResult.unsupported(),
      ProviderCredentialActionKind.revoke => service.revokeCredentials(
        providerId,
        binding: binding,
        homeDirectory: home,
      ),
    };
  }

  @override
  Future<CredentialFile?> exportCredential({
    required AgentWritableFileSystem fs,
    required String basePath,
    required String home,
    required AppProviderConfig provider,
  }) async {
    final binding = resolveCredentialBinding(provider);
    final svc = ClaudeProviderCredentialsService(
      storage: storage ?? _missingHomeStorage(),
      fs: fs as Filesystem,
      basePath: basePath,
      resolveHomeDirectory: () => home,
    );
    final path = svc.effectiveCredentialPath(
      provider.id,
      binding: binding,
      homeDirectory: home,
    );
    final content = await fs.readString(path);
    if (content == null || content.trim().isEmpty) return null;
    return CredentialFile(
      relativePath:
          '${provider.id}/${ClaudeProviderCredentialsService.credentialsFileName}',
      content: content,
    );
  }

  @override
  Widget buildExtraSection(
    BuildContext context,
    ProviderFormSectionProps props,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 16),
        ClaudeProviderFormSection(
          apiKeyField: props.apiKeyField,
          onApiKeyFieldChanged: props.onApiKeyFieldChanged,
          advancedOptionsLabel: context.l10n.appProvider.advancedOptions,
          authFieldLabel: context.l10n.appProvider.claudeAuthField,
          optionLabel: context.l10n.appProviderClaudeAuthFieldOption,
          hint: context.l10n.appProvider.claudeAuthFieldHint,
        ),
      ],
    );
  }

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

  static String sessionMemberSettingsFile(
    ConfigProfileDelegate delegate,
    String workspaceId,
    String sessionId,
    TeamMemberConfig member, {
    String? memberId,
  }) => delegate.joinWork(
    delegate.sessionToolDir(workspaceId, sessionId, toolId, memberId: memberId),
    'settings',
    '${ClaudeTeamRosterService.safeClaudePathSegment(member.id)}.json',
  );

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    final delegate = ctx.paths as ConfigProfileDelegate;
    final catalog = ctx.catalog as ConfigProfilePaths;
    final scope = ctx.scope;
    final workingDirectory = ctx.workingDirectory ?? '';
    final team = ctx.team;
    final simple = ctx.isSimple;
    final warnings = <String>[];
    final mixed = team?.teamMode == TeamMode.mixed;
    final sessionId = scope.sessionId;
    final stepSw = simple ? (Stopwatch()..start()) : null;
    if (simple) {
      appLogger.d(
        '[session-lifecycle] contributeLaunch start session=$sessionId cli=claude',
      );
    }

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

    ClaudeLaunchExtras? claude;
    if (team != null) {
      final resolver = _claudeResolver(
        catalog,
        storage: storage ?? _missingHomeStorage(),
      );
      final globalPresets = await _loadGlobalPresets(catalog);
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
          warnings.add('claude_provider_missing:${launched.id}');
        }
      }
    } else if (simple) {
      final member =
          ctx.member ??
          (throw StateError('Simple launch requires plan.member'));
      final resolver = _claudeResolver(
        catalog,
        storage: storage ?? _missingHomeStorage(),
      );
      var providerId = member.provider.trim();
      // Expert packs / empty presets often omit provider. Without a fallback,
      // official OAuth credentials are never linked into CLAUDE_CONFIG_DIR and
      // resume shows the login screen.
      if (providerId.isEmpty) {
        providerId = (await _resolveDefaultClaudeProviderId(catalog)) ?? '';
      }
      final settings = await resolver.resolve(
        providerId.isNotEmpty ? providerId : null,
      );
      final resolvedProviderId = providerId.isNotEmpty ? providerId : null;
      if (stepSw != null) {
        _logClaudeContributeLaunchStep(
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
      _logClaudeContributeLaunchStep(stepSw, 'writeMetadata', sessionId);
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
      _logClaudeContributeLaunchStep(stepSw, 'writeSettings', sessionId);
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
      _logClaudeContributeLaunchStep(stepSw, 'writeMemberProfiles', sessionId);
    }

    // Credential linking is best-effort — failures must not prevent the
    // environment from being built.  When the provider-level symlink already
    // exists (the common case when multiple members launch concurrently),
    // materializeLinkedBinding is a no-op thanks to the readSymlinkTarget guard.
    try {
      await _maybeLinkOfficialCredentials(
        delegate: delegate,
        catalog: catalog,
        crossMachine: ctx.crossMachine,
        scope: scope,
        claude: claude,
        launchedMember: ctx.member,
        warnings: warnings,
      );
    } on Object catch (e) {
      warnings.add('claude_credentials_link_error: $e');
    }
    if (stepSw != null) {
      _logClaudeContributeLaunchStep(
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
        settingsFileEnvKey: sessionMemberSettingsFile(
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
      'MCP_TOOL_TIMEOUT': '$busToolTimeoutMs',
    };
    environment.addAll(appendPromptEnv);

    if (stepSw != null) {
      stepSw.stop();
      appLogger.d(
        '[session-lifecycle] contributeLaunch done session=$sessionId cli=claude',
      );
    }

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

  Future<void> _writeRoster({
    required ConfigProfileDelegate delegate,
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
        toolId: ClaudeProviderCapability.toolId,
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
      tools: const [ClaudeProviderCapability.toolId],
    );
  }

  HomeStorage _missingHomeStorage() {
    throw StateError(
      'ClaudeProviderHost was constructed without HomeStorage; storage use requires the '
      'registry configured with CliBootstrap(storage: …).',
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
    ConfigProfilePaths catalog,
  ) async {
    final providers = await providerCatalogRepository(
      catalog,
      storage: storage ?? _missingHomeStorage(),
    ).loadProviders(const AgentId('claude'));
    if (providers.isEmpty) return null;
    if (providers.length == 1) return providers.first.id;

    for (final provider in providers) {
      if (isOfficialClaudeProvider(provider)) return provider.id;
    }
    return null;
  }

  Future<void> _maybeLinkOfficialCredentials({
    required ConfigProfileDelegate delegate,
    required ConfigProfilePaths catalog,
    required bool crossMachine,
    required LaunchProfileScope scope,
    required ClaudeLaunchExtras? claude,
    required TeamMemberConfig? launchedMember,
    required List<String> warnings,
  }) async {
    var providerId = _credentialProviderId(claude, launchedMember);
    if (providerId.isEmpty) {
      providerId = (await _resolveDefaultClaudeProviderId(catalog)) ?? '';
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
      crossMachine: crossMachine,
      sessionClaudeDir: sessionClaudeDir,
      providerId: providerId,
      warnings: warnings,
    );
  }

  Future<void> _linkOfficialClaudeCredentials({
    required ConfigProfileDelegate delegate,
    required ConfigProfilePaths catalog,
    required bool crossMachine,
    required String sessionClaudeDir,
    required String providerId,
    required List<String> warnings,
  }) async {
    final binding = await _resolveClaudeCredentialBinding(catalog, providerId);
    if (crossMachine) {
      final copied =
          await CrossMachineCredentialBridge.materializeClaudeCredential(
            storage: storage ?? _missingHomeStorage(),
            catalog: catalog,
            work: delegate,
            providerId: providerId,
            binding: binding,
          );
      if (!copied) {
        warnings.add('claude_credentials_missing');
        return;
      }
    }

    final credentials = ClaudeProviderCredentialsService(
      storage: storage ?? _missingHomeStorage(),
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
      warnings.add('claude_credentials_missing');
    }
  }

  static ClaudeProviderSettingsResolver _claudeResolver(
    ConfigProfilePaths catalog, {
    required HomeStorage storage,
  }) => ClaudeProviderSettingsResolver(
    catalog: providerCatalogRepository(catalog, storage: storage),
  );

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
    ConfigProfilePaths catalog,
    String providerId,
  ) async {
    final providers = await providerCatalogRepository(
      catalog,
      storage: storage ?? _missingHomeStorage(),
    ).loadProviders(const AgentId('claude'));
    final provider = providers.where((p) => p.id == providerId).firstOrNull;
    if (provider == null) return CredentialBindingKind.linked;
    return resolveCredentialBinding(provider);
  }

  Future<void> _writeSettings(
    ConfigProfileDelegate delegate,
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
    final metadata = await delegate.metadataWithTrustedProjects(
      metadataPath: metadataPath,
      defaultMetadata: defaultMetadata,
      defaultProjectConfig: defaultProjectConfig,
      directories: [workingDirectory, ...additionalDirectories],
    );
    await delegate.fs.atomicWrite(
      metadataPath,
      const JsonEncoder.withIndent('  ').convert(metadata),
    );
  }

  Future<Map<String, String>> _writeMemberProfiles({
    required ConfigProfileDelegate delegate,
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
    required ConfigProfileDelegate delegate,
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
      final promptContribution = await const PromptHubService().provisionForCli(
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
      claudeEntries: CatalogMcpPolicy.claudeAllowEntries(
        CatalogMcpPolicy.advertisedRegistry(),
      ),
    );
    settings = MemberRoleProvision.applySessionSshMcpAllows(
      settings,
      claudeEntries: SessionSshMcpPolicy.claudeAllowEntries,
    );
    if (!hooksAlreadyMaterialized) {
      // 收敛：内部托管 hook（agent-status / bus idle / team-lead delegate /
      // 扩展 settings-hook）经 HookSeatContextCompleter 组装为 HookEntry，
      // 与 userHooks 一起走统一 writer 渲染。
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
      // 优先级（mergeHooksInto 按 (event, url|command) 去重、保留首个）：
      // managed → delegate → extension → user。Task 18 收敛前 delegate 在
      // 链尾追加（maybeApplyTeamLeadHooks），扩展在写盘时前置——去重收敛后
      // delegate/extension 前置保持其"胜出"语义（旧链中两源命令互不碰撞，
      // 可观察行为不变；分析见 task-18-report.md）。
      final hookProviders = <HookContributionProvider>[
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
        hookLibraryProvider ?? UserHookContributionProvider(entries: userHooks),
      ];
      final assembledHooks = await completer.assemble(
        cli: const AgentId('claude'),
        member: member,
        providers: hookProviders,
      );
      final entries = assembledHooks.entries;
      // Task 19：旧 CliHookSpec 资产注册路径已删除——managed 条目全部经上方
      // completer 组装，统一 writer 渲染（bus idle Stop 现带 timeout 5，不再被
      // 无 timeout 的 registry 资产 Stop 去重压掉）。
      final hookWriter = CliToolRegistry.builtIn().capability<HookCapability>(
        const AgentId('claude'),
      );
      if (hookWriter != null && entries.isNotEmpty) {
        final hooksDir = delegate.joinWork(memberToolDir, 'hooks');
        final result =
            await ManagedHookProvisioner(
              fs: delegate.fs,
              joinWork: delegate.joinWork,
              logPrefix: '[hook-writer] claude',
            ).provision(
              writer: hookWriter,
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

  Future<List<CliPreset>> _loadGlobalPresets(ConfigProfilePaths catalog) async {
    final presetsPath = catalog.pathContext.join(
      catalog.basePath,
      'cli-presets.json',
    );
    return CliPresetsRepository(
      fs: catalog.fs,
      presetsPath: presetsPath,
    ).load();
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
    ConfigProfileDelegate delegate,
    String memberToolDir,
    Map<String, Object?>? providerSettings,
  ) async {
    final apiKey = _apiKeyFromClaudeProviderSettings(providerSettings);
    if (apiKey.isEmpty) return;

    final metadataPath = delegate.joinWork(memberToolDir, metadataFileName);
    final existing = await delegate.readMetadataFile(
      metadataPath,
      defaultMetadata,
    );
    final merged = ClaudeProviderCapability.mergeApprovedCustomApiKeyMetadata(
      existing,
      apiKey,
    );
    await delegate.writeJsonIfChanged(metadataPath, merged);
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

void _logClaudeContributeLaunchStep(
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
  appLogger.d(
    '[session-lifecycle] contributeLaunch step=$step '
    'elapsedMs=$elapsedMs session=$sessionId cli=claude$suffix',
  );
}

final _noopCatalogUpdates = _NoopListenable();

final class _NoopListenable implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
