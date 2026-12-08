import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../../l10n/agent_localization.dart';
import '../storage/home_storage.dart';
import '../cli/agent_capability_catalog.dart';
import '../terminal/terminal_transport_starter.dart';
import '../cli/member_config/member_config_inspection_capability.dart';

/// Host-owned capabilities for the built-in agents.
///
/// Plan 9 moved execution capabilities into the agent packages. What remains
/// here is host material: provider hosts, session-home plans, plugin/prompt/MCP
/// helpers, member-config inspection, ACP settings and the package-owned
/// hook/prompt support that the registry catalog still exposes to the app.
Map<AgentId, List<AgentCapability>> buildAppHostCapabilities({
  required AgentCapabilityCatalog registry,
  required HomeStorage? storage,
  required AgentHostEnvironment environment,
  CliBootstrap? bootstrap,
}) {
  final catalog = storage == null
      ? null
      : environment.providerCatalogOf(storage);

  final codebuddyModelsService = storage == null
      ? null
      : CodebuddyModelsService(storage: storage);
  final antigravityModelsService = storage == null
      ? null
      : AntigravityModelsService(storage: storage);
  const codebuddyId = AgentId('codebuddy');
  const antigravityId = AgentId('antigravity');
  const grokId = AgentId('grok');
  const claudeId = AgentId('claude');
  const opencodeId = AgentId('opencode');

  final codebuddyProviderHost = CodebuddyProviderHost(
    storage: storage,
    environment: environment,
    modelsService: codebuddyModelsService,
    catalog: catalog,
    starter: defaultTransportStarter,
    labels: (context) {
      final l10n = context.l10n;
      final cliName = l10n.agentText(
        codebuddyId,
        catalog: registry,
        'displayName',
      );
      return CodebuddyLoginLabels(
        title: l10n.credentialLogin.title(cliName: cliName),
        intro: l10n.agentText(
          codebuddyId,
          catalog: registry,
          'credentialsLoginIntro',
        ),
        starting: l10n.credentialLogin.starting(cliName: cliName),
        failed: (error) => l10n.credentialLogin.failed(error: error),
        exited: l10n.credentialLogin.exited(cliName: cliName),
        cancel: l10n.credentialLogin.cancel,
        sendLogin: l10n.agentText(
          codebuddyId,
          catalog: registry,
          'credentialsSendLogin',
        ),
        done: l10n.credentialLogin.done,
        retry: l10n.credentialLogin.retry,
      );
    },
  );
  final antigravityProviderHost = AntigravityProviderHost(
    storage: storage,
    environment: environment,
    labels: (context) {
      final l10n = context.l10n;
      final cliName = l10n.agentText(
        antigravityId,
        catalog: registry,
        'displayName',
      );
      return AntigravityLoginLabels(
        title: l10n.credentialLogin.title(cliName: cliName),
        intro: l10n.agentText(
          antigravityId,
          catalog: registry,
          'credentialsLoginIntro',
        ),
        acpIntro: l10n.agentText(
          antigravityId,
          catalog: registry,
          'credentialsLoginAcpIntro',
        ),
        starting: l10n.credentialLogin.starting(cliName: cliName),
        waiting: l10n.credentialLogin.waiting,
        browserPrompt: l10n.credentialLogin.browserPrompt,
        openBrowser: l10n.credentialLogin.openBrowser,
        copyLink: l10n.credentialLogin.copyLink,
        linkCopied: l10n.credentialLogin.linkCopied,
        adapterMissing: l10n.agentText(
          antigravityId,
          catalog: registry,
          'credentialsLoginAdapterMissing',
        ),
        failed: (error) => l10n.credentialLogin.failed(error: error),
        exited: l10n.credentialLogin.exited(cliName: cliName),
        verifyFailed: l10n.agentText(
          antigravityId,
          catalog: registry,
          'credentialsLoginVerifyFailed',
        ),
        cancel: l10n.credentialLogin.cancel,
        done: l10n.credentialLogin.done,
        retry: l10n.credentialLogin.retry,
      );
    },
    adapterInstaller: bootstrap
        ?.entry<AntigravityBootstrapEntry>(antigravityId)
        ?.acpInstaller,
  );
  final qoderModelsService = storage == null
      ? null
      : QoderModelsService(
          storage: storage,
          namespace: QoderFlavor.global.authNamespace,
          executable: QoderFlavor.global.executableName,
          configDirEnvKey: QoderFlavor.global.configDirEnvKey,
          useMachineAuthFallback: QoderFlavor.global.allowMachineAuthFallback,
        );
  QoderProviderHost qoderHost(QoderFlavor flavor) => QoderProviderHost(
    flavor: flavor,
    storage: storage,
    hostEnvironment: environment,
    loginLabels: (context) {
      final l10n = context.l10n;
      final cliName = l10n.agentText(
        flavor.cli,
        catalog: registry,
        'displayName',
      );
      final cliExecutableName = '$cliName CLI';
      return QoderLoginLabels(
        title: l10n.credentialLogin.title(cliName: cliName),
        intro: l10n.agentText(
          flavor.cli,
          catalog: registry,
          'credentialsLoginIntro',
        ),
        starting: l10n.credentialLogin.starting(cliName: cliExecutableName),
        failed: (error) => l10n.credentialLogin.failed(error: error),
        signedIn: l10n.credentialLogin.signedInSimple,
        exited: l10n.credentialLogin.exited(cliName: cliExecutableName),
        cancel: l10n.credentialLogin.cancel,
        relaunch: l10n.credentialLogin.relaunch,
        done: l10n.credentialLogin.done,
      );
    },
    starter: defaultTransportStarter,
  );
  final qoderProviderHost = qoderHost(QoderFlavor.global);
  final qoderCnModelsService = storage == null
      ? null
      : QoderModelsService(
          storage: storage,
          namespace: QoderFlavor.cn.authNamespace,
          executable: QoderFlavor.cn.executableName,
          configDirEnvKey: QoderFlavor.cn.configDirEnvKey,
          useMachineAuthFallback: QoderFlavor.cn.allowMachineAuthFallback,
        );
  final qoderCnProviderHost = qoderHost(QoderFlavor.cn);

  return {
    const AgentId('claude'): [
      ClaudeProviderHost(
        environment: environment,
        modelsService: bootstrap
            ?.entry<ClaudeBootstrapEntry>(const AgentId('claude'))
            ?.modelsService,
        credentials: bootstrap
            ?.entry<ClaudeBootstrapEntry>(const AgentId('claude'))
            ?.credentialsService,
        storage: storage,
        formLabels: (context) {
          final l10n = context.l10n;
          return ClaudeFormLabels(
            advancedOptionsLabel: l10n.appProvider.advancedOptions,
            authFieldLabel: l10n.agentText(
              claudeId,
              catalog: registry,
              'authField',
            ),
            optionLabel: (value) => l10n.agentText(
              claudeId,
              catalog: registry,
              'authFieldOptions.$value',
              fallback: value,
            ),
            hint: l10n.agentText(claudeId, catalog: registry, 'authFieldHint'),
          );
        },
      ),
      const DefaultMemberConfigInspection(),
      const ClaudeMcpCapability(),
      claudeHookSupport,
      const CacheLayoutCapability([]),
    ],
    const AgentId('codex'): [
      CodexProviderHost(
        environment: environment,
        modelsService: bootstrap
            ?.entry<CodexBootstrapEntry>(const AgentId('codex'))
            ?.modelsService,
        credentials: bootstrap
            ?.entry<CodexBootstrapEntry>(const AgentId('codex'))
            ?.credentialsService,
        cliModelsService: storage == null
            ? null
            : CodexModelsService(storage: storage),
        storage: storage,
      ),
      const DefaultMemberConfigInspection(),
      const CodexMcpCapability(),
      codexHookSupport,
    ],
    const AgentId('opencode'): [
      OpencodeProviderHost(
        environment: environment,
        modelsService: bootstrap
            ?.entry<OpencodeBootstrapEntry>(const AgentId('opencode'))
            ?.modelsService,
        storage: storage,
        formLabels: (context) {
          final l10n = context.l10n;
          return OpencodeFormLabels(
            title: l10n.agentText(
              opencodeId,
              catalog: registry,
              'subscription',
            ),
            onLabel: l10n.agentText(
              opencodeId,
              catalog: registry,
              'subscriptionOn',
            ),
            offLabel: l10n.agentText(
              opencodeId,
              catalog: registry,
              'subscriptionOff',
            ),
          );
        },
      ),
      const OpencodeHookWriter(),
      const DefaultMemberConfigInspection(),
      const DefaultAcpSettingsCapability(),
      const HookSupportCapability({
        HookEvent.userPromptSubmit: HookCliSupport(
          supported: true,
          approximate: true,
          nativeEvent: 'chat.message',
        ),
        HookEvent.preToolUse: HookCliSupport(
          supported: true,
          approximate: true,
          nativeEvent: 'tool.execute.before',
        ),
        HookEvent.postToolUse: HookCliSupport(
          supported: true,
          approximate: true,
          nativeEvent: 'tool.execute.after',
        ),
        HookEvent.permissionRequest: HookCliSupport(
          supported: true,
          approximate: true,
          nativeEvent: 'permission.asked',
        ),
        HookEvent.stop: HookCliSupport(
          supported: true,
          approximate: true,
          nativeEvent: 'session.idle',
        ),
      }),
      const CacheLayoutCapability([
        CliCacheBinding(
          cacheRel: 'package.json',
          toolRel: 'package.json',
          isFile: true,
        ),
        CliCacheBinding(
          cacheRel: 'package-lock.json',
          toolRel: 'package-lock.json',
          isFile: true,
        ),
        CliCacheBinding(cacheRel: 'node_modules', toolRel: 'node_modules'),
      ]),
    ],
    const AgentId('cursor'): [
      CursorProviderHost(
        environment: environment,
        modelsService: bootstrap
            ?.entry<CursorBootstrapEntry>(const AgentId('cursor'))
            ?.agentModelsService,
        credentials: bootstrap
            ?.entry<CursorBootstrapEntry>(const AgentId('cursor'))
            ?.credentialsService,
        storage: storage,
      ),
      CursorSessionLifecycleCapability(
        storage: storage,
        environment: environment,
      ),
      const DefaultMemberConfigInspection(),
      const DefaultAcpSettingsCapability(),
      cursorHookSupport,
      const CacheLayoutCapability([
        CliCacheBinding(
          cacheRel: 'plugins/cache',
          toolRel: 'home/.cursor/plugins/cache',
        ),
        CliCacheBinding(
          cacheRel: 'statsig-cache.json',
          toolRel: 'home/.cursor/statsig-cache.json',
          isFile: true,
        ),
      ]),
    ],
    const AgentId('doubao'): [
      const DefaultMemberConfigInspection(),
      const DoubaoSessionHomeMaterializer(),
      const HookSupportCapability({}),
      const CacheLayoutCapability([]),
    ],
    const AgentId('flashskyai'): [
      FlashskyaiProviderHost(environment: environment),
      FlashskyaiProviderImportMirrorCapability(environment: environment),
      const DefaultMemberConfigInspection(),
      const FlashskyaiMcpCapability(),
      flashskyaiHookSupport,
      const CacheLayoutCapability([]),
    ],
    const AgentId('gemini'): [
      const DefaultMemberConfigInspection(),
      const GeminiSessionHomeMaterializer(),
      const HookSupportCapability({}),
      const CacheLayoutCapability([]),
    ],
    const AgentId('grok'): [
      GrokProviderHost(
        storage: storage,
        hostEnvironment: environment,
        fallbackCredentialSource: bootstrap
            ?.entry<GrokBootstrapEntry>(const AgentId('grok'))
            ?.credentialSource,
        authority: bootstrap
            ?.entry<GrokBootstrapEntry>(const AgentId('grok'))
            ?.authority,
        adapter: bootstrap
            ?.entry<GrokBootstrapEntry>(const AgentId('grok'))
            ?.adapter,
        catalog: catalog,
        starter: defaultTransportStarter,
        modelsService: bootstrap
            ?.entry<GrokBootstrapEntry>(const AgentId('grok'))
            ?.modelsService,
        labels: (context) {
          final l10n = context.l10n;
          final cliName = l10n.agentText(
            grokId,
            catalog: registry,
            'displayName',
          );
          return GrokLoginLabels(
            title: l10n.credentialLogin.title(cliName: cliName),
            intro: l10n.agentText(
              grokId,
              catalog: registry,
              'credentialsLoginIntro',
            ),
            starting: l10n.credentialLogin.starting(cliName: cliName),
            failed: (error) => l10n.credentialLogin.failed(error: error),
            signedIn: l10n.credentialLogin.signedInSimple,
            exited: l10n.credentialLogin.exited(cliName: cliName),
            cancel: l10n.credentialLogin.cancel,
            relaunch: l10n.credentialLogin.relaunch,
            done: l10n.credentialLogin.done,
          );
        },
      ),
      const DefaultMemberConfigInspection(),
      const DefaultAcpSettingsCapability(usesSeparateAdapter: false),
      grokHookSupport,
      const CacheLayoutCapability([]),
      if (bootstrap?.entry<GrokBootstrapEntry>(const AgentId('grok'))?.adapter
          case final adapter?)
        adapter,
    ],
    const AgentId('codebuddy'): [
      CodebuddyProviderCapability(
        sessionHomeHost: codebuddyProviderHost,
        loginHost: codebuddyProviderHost,
        storage: storage,
        modelsService: codebuddyModelsService,
      ),
      const DefaultMemberConfigInspection(),
      const DefaultAcpSettingsCapability(usesSeparateAdapter: false),
      codebuddyHookSupport,
      const CacheLayoutCapability([]),
    ],
    const AgentId('copilot'): [
      CopilotProviderCapability(catalog: catalog),
      const DefaultMemberConfigInspection(),
      const DefaultAcpSettingsCapability(usesSeparateAdapter: false),
      copilotHookSupport,
      const CacheLayoutCapability([]),
    ],
    const AgentId('antigravity'): [
      AntigravityProviderCapability(
        sessionHomeHost: antigravityProviderHost,
        loginHost: antigravityProviderHost,
        modelsService: antigravityModelsService,
        credentialProbe: antigravityProviderHost.probeCredential,
      ),
      AntigravityAcpSettings(
        installer: bootstrap
            ?.entry<AntigravityBootstrapEntry>(const AgentId('antigravity'))
            ?.acpInstaller,
      ),
      const DefaultMemberConfigInspection(),
      antigravityHookSupport,
      const CacheLayoutCapability([]),
    ],
    const AgentId('qoder'): [
      QoderProviderCapability(
        flavor: QoderFlavor.global,
        sessionHomeHost: qoderProviderHost,
        loginHost: qoderProviderHost,
        formSectionHost: qoderProviderHost,
        storage: storage,
        modelsService: qoderModelsService,
      ),
      const DefaultMemberConfigInspection(),
      const DefaultAcpSettingsCapability(usesSeparateAdapter: false),
      qoderHookSupport,
      const CacheLayoutCapability([]),
    ],
    const AgentId('qoder-cn'): [
      QoderProviderCapability(
        flavor: QoderFlavor.cn,
        sessionHomeHost: qoderCnProviderHost,
        loginHost: qoderCnProviderHost,
        formSectionHost: qoderCnProviderHost,
        storage: storage,
        modelsService: qoderCnModelsService,
      ),
      const DefaultMemberConfigInspection(),
      const DefaultAcpSettingsCapability(usesSeparateAdapter: false),
      qoderCnHookSupport,
      const CacheLayoutCapability([]),
    ],
  };
}
