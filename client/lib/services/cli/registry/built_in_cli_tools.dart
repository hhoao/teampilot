import '../../provider/agent_oauth_authority_adapter.dart';
import '../../../repositories/app_provider_repository.dart';
import '../../storage/home_storage.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';

import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'capabilities/acp_settings_capability.dart';
import 'capabilities/member_config_inspection_capability.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../terminal/terminal_transport_starter.dart';
import '../../../l10n/l10n_extensions.dart';
import '../../../widgets/app_provider/cli_effort_picker_field.dart';
import 'capabilities/cli_session_capability.dart';
import 'capabilities/plugin_capability.dart';
import 'capabilities/workspace_base_info_capability.dart';
import 'cli_tool_registry.dart';
import '../antigravity/remote_login_builder.dart';

void registerBuiltInCliTools(
  CliToolRegistry registry, {
  CliBootstrap? bootstrap,
}) {
  final claudeEntry = bootstrap?.entry<ClaudeBootstrapEntry>(
    const AgentId('claude'),
  );
  final codexEntry = bootstrap?.entry<CodexBootstrapEntry>(
    const AgentId('codex'),
  );
  final opencodeEntry = bootstrap?.entry<OpencodeBootstrapEntry>(
    const AgentId('opencode'),
  );
  final cursorEntry = bootstrap?.entry<CursorBootstrapEntry>(
    const AgentId('cursor'),
  );
  final geminiEntry = bootstrap?.entry<GeminiBootstrapEntry>(
    const AgentId('gemini'),
  );
  final grokEntry = bootstrap?.entry<GrokBootstrapEntry>(const AgentId('grok'));
  final storage = bootstrap?.storage;
  // Transitional: capability constructors still take the app HomeStorage
  // (credential host runners need its RuntimeContext). Production and tests
  // always pass one; a port-only bootstrap keeps the pre-configure defaults.
  final homeStorage = storage is HomeStorage ? storage : null;
  final catalog = homeStorage == null
      ? null
      : AppProviderRepository(
          basePath: homeStorage.paths.basePath,
          fs: homeStorage.fs,
          storage: homeStorage,
        );

  registry.register(
    ClaudeCliTool(
      // Auth is resolved lazily from buildEnvironment, not at construction.
      acp: ClaudeAcpCapability(
        authSource: claudeEntry?.acpAuthSource,
        locateAdapter: (_) => locateClaudeAcpAdapter(),
      ),
      headless: ClaudeHeadlessCapability(storage: homeStorage),
    ),
  );
  registry.decorate(const AgentId('claude'), [
    ClaudeProviderHost(
      modelsService: claudeEntry?.modelsService,
      credentials: claudeEntry?.credentialsService,
      storage: homeStorage,
      formLabels: (context) {
        final l10n = context.l10n;
        return ClaudeFormLabels(
          advancedOptionsLabel: l10n.appProvider.advancedOptions,
          authFieldLabel: l10n.appProvider.claudeAuthField,
          optionLabel: l10n.appProviderClaudeAuthFieldOption,
          hint: l10n.appProvider.claudeAuthFieldHint,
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
  ]);
  registry.register(
    CodexCliTool(
      acp: CodexAcpCapability(
        authSource: codexEntry?.acpAuthSource,
        locateAdapter: (_) => locateCodexAcpAdapter(),
        codexPathSource: codexEntry?.codexPathSource,
      ),
    ),
  );
  registry.decorate(const AgentId('codex'), [
    CodexProviderHost(
      modelsService: codexEntry?.modelsService,
      credentials: codexEntry?.credentialsService,
      cliModelsService: homeStorage == null
          ? null
          : CodexModelsService(storage: homeStorage),
      storage: homeStorage,
    ),
    CodexHeadlessCapability(storage: homeStorage, providerCatalog: catalog),
    const DefaultMemberConfigInspection(),
    const CodexMcpCapability(),
    const DefaultAcpSettingsCapability(
      usesSeparateAdapter: true,
      adapterExecutableName: CodexAcpCapability.adapterName,
      adapterInstaller: CodexAcpAdapterInstaller(),
    ),
  ]);
  registry.register(OpencodeCliTool());
  registry.decorate(const AgentId('opencode'), [
    OpencodeProviderHost(
      modelsService: opencodeEntry?.modelsService,
      storage: homeStorage,
      formLabels: (context) {
        final l10n = context.l10n;
        return OpencodeFormLabels(
          title: l10n.appProvider.opencodeSubscription,
          onLabel: l10n.appProvider.opencodeSubscriptionOn,
          offLabel: l10n.appProvider.opencodeSubscriptionOff,
        );
      },
    ),
    OpencodeHeadlessCapability(storage: homeStorage, providerCatalog: catalog),
    const OpencodeHookWriter(),
    const DefaultMemberConfigInspection(),
    const DefaultAcpSettingsCapability(),
  ]);
  registry.register(CursorCliTool());
  registry.decorate(const AgentId('cursor'), [
    CursorProviderHost(
      modelsService: cursorEntry?.agentModelsService,
      credentials: cursorEntry?.credentialsService,
      storage: homeStorage,
    ),
    CursorSessionLifecycleCapability(storage: homeStorage),
    CursorHeadlessCapability(storage: homeStorage, providerCatalog: catalog),
    const CursorTerminalBehavior(),
    const DefaultMemberConfigInspection(),
    const DefaultAcpSettingsCapability(),
  ]);

  registry.register(const FlashskyaiCliTool());
  registry.decorate(const AgentId('flashskyai'), [
    const FlashskyaiProviderHost(),
    FlashskyaiHeadlessCapability(storage: homeStorage),
    const DefaultMemberConfigInspection(),
    const FlashskyaiMcpCapability(),
  ]);

  registry.register(
    GeminiCliTool(
      // Non-const when a bootstrap entry supplies the credential source;
      // the pre-configure default omits GEMINI_API_KEY from the agent env.
      acp: GeminiAcpCapability(credentialSource: geminiEntry?.credentialSource),
    ),
  );
  // The package tool owns everything whose closure is in the gemini package.
  // These two still need host types (app member-config model, session-home
  // contract), so the host attaches them to the same registry entry.
  registry.decorate(const AgentId('gemini'), const [
    DefaultMemberConfigInspection(),
    GeminiSessionHomeMaterializer(),
  ]);

  registry.register(
    GrokCliTool(
      acp: GrokAcpCapability(credentialSource: grokEntry?.credentialSource),
    ),
  );
  // Real runtime assembly injects the control-plane adapter; the pre-configure
  // registry (launch-arg assembly only) has none. Keep it a first-class
  // capability so `auth_required` recovery can find it.
  final grokSessionCredential = grokEntry?.adapter;
  registry.decorate(const AgentId('grok'), [
    GrokProviderHost(
      storage: homeStorage,
      fallbackCredentialSource: grokEntry?.credentialSource,
      authority: grokEntry?.authority,
      adapter: grokEntry?.adapter,
      catalog: catalog,
      starter: defaultTransportStarter,
      labels: (context) {
        final l10n = context.l10n;
        return GrokLoginLabels(
          title: l10n.grok.credentialsLoginTitle,
          intro: l10n.grok.credentialsLoginIntro,
          starting: l10n.grok.credentialsLoginStarting,
          failed: (error) => l10n.grok.credentialsLoginFailed(error: error),
          signedIn: l10n.grok.credentialsSignedIn,
          exited: l10n.grok.credentialsLoginExited,
          cancel: l10n.grok.credentialsCancel,
          relaunch: l10n.grok.credentialsRelaunch,
          done: l10n.grok.credentialsDone,
        );
      },
    ),
    GrokHeadlessCapability(
      storage: homeStorage,
      providerCatalog: catalog,
      authority: grokEntry?.authority,
    ),
    const DefaultMemberConfigInspection(),
    const DefaultAcpSettingsCapability(usesSeparateAdapter: false),
    if (grokSessionCredential != null) grokSessionCredential,
  ]);

  final codebuddyModelsService = homeStorage == null
      ? null
      : CodebuddyModelsService(storage: homeStorage);
  final codebuddyProviderHost = CodebuddyProviderHost(
    storage: homeStorage,
    modelsService: codebuddyModelsService,
    catalog: catalog,
    starter: defaultTransportStarter,
    labels: (context) {
      final l10n = context.l10n;
      return CodebuddyLoginLabels(
        title: l10n.codebuddy.credentialsLoginTitle,
        intro: l10n.codebuddy.credentialsLoginIntro,
        starting: l10n.codebuddy.credentialsLoginStarting,
        failed: (error) => l10n.codebuddy.credentialsLoginFailed(error: error),
        exited: l10n.codebuddy.credentialsLoginExited,
        cancel: l10n.codebuddy.credentialsCancel,
        sendLogin: l10n.codebuddy.credentialsSendLogin,
        done: l10n.codebuddy.credentialsDone,
        retry: l10n.codebuddy.credentialsRetry,
      );
    },
  );
  registry.register(const CodebuddyCliTool());
  registry.decorate(const AgentId('codebuddy'), [
    CodebuddyProviderCapability(
      sessionHomeHost: codebuddyProviderHost,
      loginHost: codebuddyProviderHost,
      storage: homeStorage,
      modelsService: codebuddyModelsService,
    ),
    CodebuddyHeadlessCapability(storage: homeStorage),
    const DefaultMemberConfigInspection(),
    const DefaultAcpSettingsCapability(usesSeparateAdapter: false),
  ]);

  final antigravityEntry = bootstrap?.entry<AntigravityBootstrapEntry>(
    const AgentId('antigravity'),
  );
  final antigravityModelsService = homeStorage == null
      ? null
      : AntigravityModelsService(storage: homeStorage);
  final antigravityProviderHost = AntigravityProviderHost(
    storage: homeStorage,
    labels: (context) {
      final l10n = context.l10n;
      return AntigravityLoginLabels(
        title: l10n.antigravity.credentialsLoginTitle,
        intro: l10n.antigravity.credentialsLoginIntro,
        starting: l10n.antigravity.credentialsLoginStarting,
        failed: (error) =>
            l10n.antigravity.credentialsLoginFailed(error: error),
        exited: l10n.antigravity.credentialsLoginExited,
        verifyFailed: l10n.antigravity.credentialsLoginVerifyFailed,
        cancel: l10n.antigravity.credentialsCancel,
        done: l10n.antigravity.credentialsDone,
        retry: l10n.antigravity.credentialsRetry,
      );
    },
    starter: defaultTransportStarter,
    remoteLogin: buildAntigravityRemoteLogin,
  );
  registry.register(const AntigravityCliTool());
  registry.decorate(const AgentId('antigravity'), [
    AntigravityProviderCapability(
      sessionHomeHost: antigravityProviderHost,
      loginHost: antigravityProviderHost,
      modelsService: antigravityModelsService,
    ),
    AntigravityAcpSettings(installer: antigravityEntry?.acpInstaller),
    const DefaultMemberConfigInspection(),
  ]);
  final qoderModelsService = homeStorage == null
      ? null
      : QoderModelsService(
          storage: homeStorage,
          namespace: QoderFlavor.global.authNamespace,
          executable: QoderFlavor.global.executableName,
          configDirEnvKey: QoderFlavor.global.configDirEnvKey,
          useMachineAuthFallback: QoderFlavor.global.allowMachineAuthFallback,
        );
  QoderProviderHost qoderHost(QoderFlavor flavor) => QoderProviderHost(
    flavor: flavor,
    storage: homeStorage,
    formLabels: (context) {
      final l10n = context.l10n;
      return QoderFormLabels(
        advancedOptionsLabel: l10n.appProvider.advancedOptions,
        effortLabel: l10n.provider.effortLevel,
        contextWindowLabel: l10n.qoder.contextWindow,
        contextWindowHint: l10n.qoder.contextWindowHint,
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
        title: l10n.qoder.credentialsLoginTitle,
        intro: l10n.qoder.credentialsLoginIntro,
        starting: l10n.qoder.credentialsLoginStarting,
        failed: (error) => l10n.qoder.credentialsLoginFailed(error: error),
        signedIn: l10n.qoder.credentialsSignedIn,
        exited: l10n.qoder.credentialsLoginExited,
        cancel: l10n.qoder.credentialsCancel,
        relaunch: l10n.qoder.credentialsRelaunch,
        done: l10n.qoder.credentialsDone,
      );
    },
    starter: defaultTransportStarter,
  );
  final qoderProviderHost = qoderHost(QoderFlavor.global);
  registry.register(QoderCliTool(flavor: QoderFlavor.global));
  registry.decorate(const AgentId('qoder'), [
    QoderProviderCapability(
      flavor: QoderFlavor.global,
      sessionHomeHost: qoderProviderHost,
      loginHost: qoderProviderHost,
      formSectionHost: qoderProviderHost,
      storage: homeStorage,
      modelsService: qoderModelsService,
    ),
    QoderHeadlessCapability(
      flavor: QoderFlavor.global,
      storage: homeStorage,
      providerCatalog: catalog,
    ),
    const DefaultMemberConfigInspection(),
    const DefaultAcpSettingsCapability(usesSeparateAdapter: false),
  ]);
  final qoderCnModelsService = homeStorage == null
      ? null
      : QoderModelsService(
          storage: homeStorage,
          namespace: QoderFlavor.cn.authNamespace,
          executable: QoderFlavor.cn.executableName,
          configDirEnvKey: QoderFlavor.cn.configDirEnvKey,
          useMachineAuthFallback: QoderFlavor.cn.allowMachineAuthFallback,
        );
  final qoderCnProviderHost = qoderHost(QoderFlavor.cn);
  registry.register(QoderCliTool(flavor: QoderFlavor.cn));
  registry.decorate(const AgentId('qoder-cn'), [
    QoderProviderCapability(
      flavor: QoderFlavor.cn,
      sessionHomeHost: qoderCnProviderHost,
      loginHost: qoderCnProviderHost,
      formSectionHost: qoderCnProviderHost,
      storage: homeStorage,
      modelsService: qoderCnModelsService,
    ),
    QoderHeadlessCapability(
      flavor: QoderFlavor.cn,
      storage: homeStorage,
      providerCatalog: catalog,
    ),
    const DefaultMemberConfigInspection(),
    const DefaultAcpSettingsCapability(usesSeparateAdapter: false),
  ]);

  assert(
    builtInAgentIds.every((cli) => registry.tryGet(cli) != null),
    'Every AgentIdentityRef must have a registered definition',
  );
  assert(
    registry.all.length == builtInAgentIds.length,
    'Registry must not contain extra definitions beyond builtInAgentIds',
  );
  assert(
    builtInAgentIds.every(
      (cli) => registry.capability<ProviderCapability>(cli) != null,
    ),
    'Every AgentIdentityRef must register ProviderCapability',
  );
  assert(
    builtInAgentIds.every(
      (cli) =>
          registry.capability<MemberConfigInspectionCapability>(cli) != null,
    ),
    'Every AgentIdentityRef must register MemberConfigInspectionCapability',
  );
  _verifyRequired<CliSessionCapability>(registry);
  _verifyRequired<TeamBehaviorCapability>(registry);
  _verifyRequired<CliExecutableCapability>(registry);
  _verifyRequired<TerminalBehaviorCapability>(registry);
  _verifyRequired<PluginCapability>(registry);
  _verifyRequired<ChatInteractionCapability>(registry);
  _verifyRequired<RuntimeEventCapability>(registry);
  _verifyRequired<WorkspaceBaseInfoCapability>(registry);
  _verifyRequired<CliTransportCapability>(registry);
  assert(
    builtInAgentIds.every((cli) {
      final transport = registry.capability<CliTransportCapability>(cli);
      return transport != null &&
          transport.supports(CliTransport.acp) ==
              (registry.capability<AcpCapability>(cli) != null);
    }),
    'CliTransportCapability ACP membership must match AcpCapability',
  );
  _verifyNativeTeamRegistration(registry);
  _verifyMemberAgentPresetRegistration(registry);
}

void _verifyRequired<T extends CliCapability>(CliToolRegistry registry) {
  assert(
    builtInAgentIds.every((cli) => registry.capability<T>(cli) != null),
    'Every AgentIdentityRef must register ${T.toString()}',
  );
}

void _verifyMemberAgentPresetRegistration(CliToolRegistry registry) {
  const allowed = {'claude', 'flashskyai'};
  final presetIds = {
    for (final def in registry.all.where(
      (d) => registry.memberAgentPresetStyle(d.id) != null,
    ))
      def.id.value,
  };
  if (presetIds.length != allowed.length ||
      !allowed.every(presetIds.contains)) {
    throw StateError(
      'Member agent preset is limited to CLIs exposing an agent preset '
      'style via TeamBehaviorCapability; '
      'got ${presetIds.join(', ')}',
    );
  }
}

void _verifyNativeTeamRegistration(CliToolRegistry registry) {
  const allowed = {'claude', 'flashskyai'};
  final nativeIds = {
    for (final def in registry.nativeTeamLaunchable) def.id.value,
  };
  if (nativeIds.length != allowed.length ||
      !allowed.every(nativeIds.contains)) {
    throw StateError(
      'Native team mode is limited to CLIs exposing native team support via '
      'TeamBehaviorCapability; '
      'got ${nativeIds.join(', ')}',
    );
  }
}
