import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../../l10n/agent_localization.dart';
import '../../repositories/app_provider_repository.dart';
import '../../widgets/app_provider/cli_effort_picker_field.dart';
import '../storage/home_storage.dart';
import '../terminal/terminal_transport_starter.dart';
import '../cli/member_config/member_config_inspection_capability.dart';

/// Host-owned capabilities for the built-in agents.
///
/// Plan 9 moved execution capabilities into the agent packages. What remains
/// here is host material: provider hosts, session-home plans, plugin/prompt/MCP
/// helpers, member-config inspection, ACP settings and the package-owned
/// hook/prompt support that the registry catalog still exposes to the app.
Map<AgentId, List<AgentCapability>> buildAppHostCapabilities({
  required HomeStorage? storage,
  required AgentHostEnvironment environment,
  CliBootstrap? bootstrap,
}) {
  final catalog = storage == null
      ? null
      : AppProviderRepository(
          basePath: storage.paths.basePath,
          fs: storage.fs,
          storage: storage,
        );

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
      return CodebuddyLoginLabels(
        title: l10n.agentText(codebuddyId, 'credentialsLoginTitle'),
        intro: l10n.agentText(codebuddyId, 'credentialsLoginIntro'),
        starting: l10n.agentText(codebuddyId, 'credentialsLoginStarting'),
        failed: (error) => l10n.agentText(
          codebuddyId,
          'credentialsLoginFailed',
          namedArgs: {#error: error},
        ),
        exited: l10n.agentText(codebuddyId, 'credentialsLoginExited'),
        cancel: l10n.agentText(codebuddyId, 'credentialsCancel'),
        sendLogin: l10n.agentText(codebuddyId, 'credentialsSendLogin'),
        done: l10n.agentText(codebuddyId, 'credentialsDone'),
        retry: l10n.agentText(codebuddyId, 'credentialsRetry'),
      );
    },
  );
  final antigravityProviderHost = AntigravityProviderHost(
    storage: storage,
    environment: environment,
    labels: (context) {
      final l10n = context.l10n;
      return AntigravityLoginLabels(
        title: l10n.agentText(antigravityId, 'credentialsLoginTitle'),
        intro: l10n.agentText(antigravityId, 'credentialsLoginIntro'),
        starting: l10n.agentText(antigravityId, 'credentialsLoginStarting'),
        failed: (error) => l10n.agentText(
          antigravityId,
          'credentialsLoginFailed',
          namedArgs: {#error: error},
        ),
        exited: l10n.agentText(antigravityId, 'credentialsLoginExited'),
        verifyFailed: l10n.agentText(
          antigravityId,
          'credentialsLoginVerifyFailed',
        ),
        cancel: l10n.agentText(antigravityId, 'credentialsCancel'),
        done: l10n.agentText(antigravityId, 'credentialsDone'),
        retry: l10n.agentText(antigravityId, 'credentialsRetry'),
      );
    },
    starter: defaultTransportStarter,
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
    formLabels: (context) {
      final l10n = context.l10n;
      return QoderFormLabels(
        advancedOptionsLabel: l10n.appProvider.advancedOptions,
        effortLabel: l10n.provider.effortLevel,
        contextWindowLabel: l10n.agentText(flavor.cli, 'contextWindow'),
        contextWindowHint: l10n.agentText(flavor.cli, 'contextWindowHint'),
      );
    },
    effortFieldBuilder:
        (
          context, {
          required value,
          required model,
          required provider,
          required onChanged,
        }) => CliEffortPickerField(
          cli: flavor.cli,
          value: value,
          model: model,
          provider: provider,
          onChanged: onChanged,
        ),
    loginLabels: (context) {
      final l10n = context.l10n;
      return QoderLoginLabels(
        title: l10n.agentText(flavor.cli, 'credentialsLoginTitle'),
        intro: l10n.agentText(flavor.cli, 'credentialsLoginIntro'),
        starting: l10n.agentText(flavor.cli, 'credentialsLoginStarting'),
        failed: (error) => l10n.agentText(
          flavor.cli,
          'credentialsLoginFailed',
          namedArgs: {#error: error},
        ),
        signedIn: l10n.agentText(flavor.cli, 'credentialsSignedIn'),
        exited: l10n.agentText(flavor.cli, 'credentialsLoginExited'),
        cancel: l10n.agentText(flavor.cli, 'credentialsCancel'),
        relaunch: l10n.agentText(flavor.cli, 'credentialsRelaunch'),
        done: l10n.agentText(flavor.cli, 'credentialsDone'),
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
            authFieldLabel: l10n.agentText(claudeId, 'authField'),
            optionLabel: (value) => l10n.agentText(
              claudeId,
              'authFieldOptions.$value',
              fallback: value,
            ),
            hint: l10n.agentText(claudeId, 'authFieldHint'),
          );
        },
      ),
      const DefaultMemberConfigInspection(),
      const ClaudeMcpCapability(),
      const DefaultAcpSettingsCapability(
        usesSeparateAdapter: true,
        adapterExecutableName: ClaudeAcpCapability.adapterName,
        adapterInstaller: ClaudeAcpAdapterInstaller(),
      ),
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
      const DefaultAcpSettingsCapability(
        usesSeparateAdapter: true,
        adapterExecutableName: CodexAcpCapability.adapterName,
        adapterInstaller: CodexAcpAdapterInstaller(),
      ),
      codexHookSupport,
      const CacheLayoutCapability([
        CliCacheBinding(cacheRel: 'tmp-plugins', toolRel: '.tmp/plugins'),
        CliCacheBinding(cacheRel: 'plugins-cache', toolRel: 'plugins/cache'),
        CliCacheBinding(
          cacheRel: 'remote-plugin-catalog',
          toolRel: 'cache/remote_plugin_catalog',
        ),
      ]),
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
            title: l10n.agentText(opencodeId, 'subscription'),
            onLabel: l10n.agentText(opencodeId, 'subscriptionOn'),
            offLabel: l10n.agentText(opencodeId, 'subscriptionOff'),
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
    const AgentId('flashskyai'): [
      FlashskyaiProviderHost(environment: environment),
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
        labels: (context) {
          final l10n = context.l10n;
          return GrokLoginLabels(
            title: l10n.agentText(grokId, 'credentialsLoginTitle'),
            intro: l10n.agentText(grokId, 'credentialsLoginIntro'),
            starting: l10n.agentText(grokId, 'credentialsLoginStarting'),
            failed: (error) => l10n.agentText(
              grokId,
              'credentialsLoginFailed',
              namedArgs: {#error: error},
            ),
            signedIn: l10n.agentText(grokId, 'credentialsSignedIn'),
            exited: l10n.agentText(grokId, 'credentialsLoginExited'),
            cancel: l10n.agentText(grokId, 'credentialsCancel'),
            relaunch: l10n.agentText(grokId, 'credentialsRelaunch'),
            done: l10n.agentText(grokId, 'credentialsDone'),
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
    const AgentId('antigravity'): [
      AntigravityProviderCapability(
        sessionHomeHost: antigravityProviderHost,
        loginHost: antigravityProviderHost,
        modelsService: antigravityModelsService,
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
