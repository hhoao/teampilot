import 'dart:async';
import 'dart:io';

import '../../models/ai_feature_setting.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import '../../repositories/app_provider_repository.dart';
import '../agent_runtime/headless_runtime_execution.dart';
import '../agent_runtime/production_agent_runtime.dart';
import '../cli/registry/agent_ports/agent_catalog.dart';
import '../storage/home_storage.dart';

/// Thrown when a headless AI call cannot run or fails.
class HeadlessAiException implements Exception {
  HeadlessAiException(this.message);
  final String message;
  @override
  String toString() => 'HeadlessAiException: $message';
}

class HeadlessAiResult {
  const HeadlessAiResult({
    required this.text,
    required this.rawStdout,
    required this.exitCode,
  });
  final String text;
  final String rawStdout;
  final int exitCode;
}

typedef HeadlessProviderResolver =
    Future<AppProviderConfig?> Function(AgentId cli, String id);

typedef HeadlessExecutableResolver = Future<String?> Function(String name);

typedef HeadlessRuntimeRunner =
    Future<({String text, String rawStdout, int exitCode})> Function(
      HeadlessRuntimeExecution execution, {
      required void Function(String line) onLine,
    });

Future<({String text, String rawStdout, int exitCode})> _runHeadlessRuntime(
  HeadlessRuntimeExecution execution, {
  required void Function(String line) onLine,
}) => execution.run(onLine: onLine);

typedef HeadlessCapabilityResolver =
    Future<HeadlessCapability?> Function(AgentIdentityRef cli);

/// Runs a single one-shot CLI call for AI features through the package runtime.
/// Credential/config provisioning remains capability-owned; process execution
/// belongs to `LaunchPlan -> ApplyPlan -> SeatRuntime`.
class HeadlessAiService {
  /// Prompts longer than this are delivered via stdin (when the CLI supports
  /// it) instead of argv. Well below the ~8,100-char effective command-line
  /// limit of npm `.cmd` shims on Windows.
  static const int _stdinPromptThreshold = 2000;

  HeadlessAiService({
    required HomeStorage storage,
    ProductionAgentRuntimeOwner? runtimeOwner,
    AgentCapabilityCatalog? registry,
    HeadlessProviderResolver? resolveProvider,
    HeadlessExecutableResolver? resolveExecutable,
    HeadlessRuntimeRunner? runRuntime,
    HeadlessCapabilityResolver? resolveHeadlessCapability,
    HeadlessCapability? Function(AgentIdentityRef)? resolveProvisionCapability,
    Future<Directory> Function()? tempDirFactory,
  }) : _storage = storage,
       _runtimeOwner = runtimeOwner,
       _registry = registry ?? AgentCatalog.instance,
       _resolveProvider =
           resolveProvider ?? AppProviderRepository(storage: storage).findById,
       _resolveExecutable =
           resolveExecutable ?? ((name) => CliToolLocator(name).locate()),
       _runRuntime = runRuntime ?? _runHeadlessRuntime,
       _runtimeOwnerRequired = runRuntime == null,
       _resolveHeadlessCapability =
           resolveHeadlessCapability ??
           ((cli) async {
             final owner = runtimeOwner;
             if (owner != null) {
               return owner.packageCapability<HeadlessCapability>(cli.agentId);
             }
             return (registry ?? AgentCatalog.instance)
                 .capability<HeadlessCapability>(cli);
           }),
       _resolveProvisionCapability = resolveProvisionCapability,
       _tempDirFactory =
           tempDirFactory ??
           (() => Directory.systemTemp.createTemp('tp_headless_'));

  final HomeStorage _storage;
  final ProductionAgentRuntimeOwner? _runtimeOwner;
  final AgentCapabilityCatalog _registry;
  final HeadlessProviderResolver _resolveProvider;
  final HeadlessExecutableResolver _resolveExecutable;
  final HeadlessRuntimeRunner _runRuntime;
  final bool _runtimeOwnerRequired;
  final HeadlessCapabilityResolver _resolveHeadlessCapability;

  /// Test seam to override (or disable, by returning null) per-CLI provisioning.
  /// Defaults to the CLI's [HeadlessCapability].
  final HeadlessCapability? Function(AgentIdentityRef)?
  _resolveProvisionCapability;
  final Future<Directory> Function() _tempDirFactory;

  Future<HeadlessAiResult> run({
    required AiFeatureSetting setting,
    required String prompt,
    bool expectJson = false,
    String? workingDirectory,
    List<String> additionalDirectories = const [],
    String? fixedSessionId,
    String? resumeSessionId,
    LaunchSecurityPolicy securityPolicy = LaunchSecurityPolicy.fullAccess,
    String teamExtraArgs = '',
    String memberExtraArgs = '',
    bool useWslPaths = false,
    Duration timeout = const Duration(seconds: 90),
  }) async {
    final cli = setting.cli;
    final cap = await _resolveHeadlessCapability(cli);
    if (cap == null || !cap.isSupported) {
      throw HeadlessAiException(
        'Headless mode is not supported for ${cli.value}.',
      );
    }
    if (await _runtimeCapability<
          HeadlessCredentialProvisioningPendingCapability
        >(cli) !=
        null) {
      throw HeadlessAiException(
        'Headless mode for ${cli.value} is not available yet.',
      );
    }

    final provider = await _resolveProvider(cli.agentId, setting.providerId);
    final model = setting.model.trim().isNotEmpty
        ? setting.model.trim()
        : (provider?.defaultModel.trim() ?? '');
    final effort = await _resolveEffort(cli, model, provider, setting.effort);

    // Long prompts go via stdin: as argv they can exceed the ~8k-char
    // cmd.exe command-line limit of npm `.cmd` shims on Windows.
    final promptViaStdin =
        cap.supportsPromptStdin && prompt.length > _stdinPromptThreshold;

    final dir = await _tempDirFactory();
    try {
      final ctx = HeadlessLaunchContext(
        agent: cli.value,
        prompt: prompt,
        model: model,
        effort: effort,
        configDir: dir.path,
        providerId: setting.providerId,
        workingDirectory: workingDirectory,
        additionalDirectories: additionalDirectories,
        fixedSessionId: fixedSessionId,
        resumeSessionId: resumeSessionId,
        securityPolicy: securityPolicy,
        teamExtraArgs: teamExtraArgs,
        memberExtraArgs: memberExtraArgs,
        useWslPaths: useWslPaths,
        expectJson: expectJson,
        promptViaStdin: promptViaStdin,
      );

      final provisionCap = _resolveProvisionCapability != null
          ? _resolveProvisionCapability(cli)
          : cap;
      final provision = provisionCap == null
          ? const HeadlessProvisionResult()
          : await provisionCap.provision(
              HeadlessProvisionContext(
                provider: provider,
                providerId: setting.providerId,
                model: model,
                effort: effort,
                configDir: dir.path,
                workingDirectory: workingDirectory,
                additionalDirectories: additionalDirectories,
                securityPolicy: securityPolicy,
                useWslPaths: useWslPaths,
              ),
            );
      if (!provision.credentialsReady) {
        throw HeadlessAiException(_credentialsMessage(cli, provision.warnings));
      }

      final exe = await _resolveExecutable(cap.executable);
      if (exe == null) {
        throw HeadlessAiException('${cap.executable} not found on PATH.');
      }

      try {
        final runtimeOwner = _runtimeOwner;
        if (_runtimeOwnerRequired && runtimeOwner == null) {
          throw HeadlessAiException('Agent runtime is not configured.');
        }
        final result = await _runRuntime(
          HeadlessRuntimeExecution(
            storage: _storage,
            runtimeOwner: runtimeOwner,
            registry: _registry,
            capability: cap,
            context: ctx,
            provision: provision,
            executable: exe,
            timeout: timeout,
          ),
          onLine: (_) {},
        );
        return HeadlessAiResult(
          text: result.text,
          rawStdout: result.rawStdout,
          exitCode: result.exitCode,
        );
      } on TimeoutException {
        throw HeadlessAiException(
          'AI call timed out after ${timeout.inSeconds}s.',
        );
      } on StateError catch (error) {
        throw HeadlessAiException(error.message);
      }
    } finally {
      if (await dir.exists()) {
        try {
          await dir.delete(recursive: true);
        } on FileSystemException {
          // Best-effort cleanup; ignore.
        }
      }
    }
  }

  /// One-shot call that streams NDJSON events. [onEvent] is invoked per stdout
  /// line; the final text is taken from the terminal `streamResultText`, or the
  /// accumulated stdout if the CLI doesn't stream. All IO is injectable.
  Future<HeadlessAiResult> runStreaming({
    required AiFeatureSetting setting,
    required String prompt,
    required void Function(String line) onEvent,
    String? workingDirectory,
    List<String> additionalDirectories = const [],
    String? fixedSessionId,
    String? resumeSessionId,
    LaunchSecurityPolicy securityPolicy = LaunchSecurityPolicy.fullAccess,
    String teamExtraArgs = '',
    String memberExtraArgs = '',
    bool useWslPaths = false,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    final cli = setting.cli;
    final cap = await _resolveHeadlessCapability(cli);
    if (cap == null || !cap.isSupported) {
      throw HeadlessAiException(
        'Headless mode is not supported for ${cli.value}.',
      );
    }
    if (await _runtimeCapability<
          HeadlessCredentialProvisioningPendingCapability
        >(cli) !=
        null) {
      throw HeadlessAiException(
        'Headless mode for ${cli.value} is not available yet.',
      );
    }

    final provider = await _resolveProvider(cli.agentId, setting.providerId);
    final model = setting.model.trim().isNotEmpty
        ? setting.model.trim()
        : (provider?.defaultModel.trim() ?? '');
    final effort = await _resolveEffort(cli, model, provider, setting.effort);

    // Long prompts go via stdin: as argv they can exceed the ~8k-char
    // cmd.exe command-line limit of npm `.cmd` shims on Windows.
    final promptViaStdin =
        cap.supportsPromptStdin && prompt.length > _stdinPromptThreshold;

    final dir = await _tempDirFactory();
    try {
      final ctx = HeadlessLaunchContext(
        agent: cli.value,
        prompt: prompt,
        model: model,
        effort: effort,
        configDir: dir.path,
        providerId: setting.providerId,
        workingDirectory: workingDirectory,
        additionalDirectories: additionalDirectories,
        fixedSessionId: fixedSessionId,
        resumeSessionId: resumeSessionId,
        securityPolicy: securityPolicy,
        teamExtraArgs: teamExtraArgs,
        memberExtraArgs: memberExtraArgs,
        useWslPaths: useWslPaths,
        expectJson: true,
        stream: cap.supportsStreaming,
        promptViaStdin: promptViaStdin,
      );

      final provisionCap = _resolveProvisionCapability != null
          ? _resolveProvisionCapability(cli)
          : cap;
      final provision = provisionCap == null
          ? const HeadlessProvisionResult()
          : await provisionCap.provision(
              HeadlessProvisionContext(
                provider: provider,
                providerId: setting.providerId,
                model: model,
                effort: effort,
                configDir: dir.path,
                workingDirectory: workingDirectory,
                additionalDirectories: additionalDirectories,
                securityPolicy: securityPolicy,
                useWslPaths: useWslPaths,
              ),
            );
      if (!provision.credentialsReady) {
        throw HeadlessAiException(_credentialsMessage(cli, provision.warnings));
      }

      final exe = await _resolveExecutable(cap.executable);
      if (exe == null) {
        throw HeadlessAiException('${cap.executable} not found on PATH.');
      }

      try {
        final runtimeOwner = _runtimeOwner;
        if (_runtimeOwnerRequired && runtimeOwner == null) {
          throw HeadlessAiException('Agent runtime is not configured.');
        }
        final result = await _runRuntime(
          HeadlessRuntimeExecution(
            storage: _storage,
            runtimeOwner: runtimeOwner,
            registry: _registry,
            capability: cap,
            context: ctx,
            provision: provision,
            executable: exe,
            timeout: timeout,
          ),
          onLine: onEvent,
        );
        return HeadlessAiResult(
          text: result.text,
          rawStdout: result.rawStdout,
          exitCode: result.exitCode,
        );
      } on TimeoutException {
        throw HeadlessAiException(
          'AI call timed out after ${timeout.inSeconds}s.',
        );
      } on StateError catch (error) {
        throw HeadlessAiException(error.message);
      }
    } finally {
      if (await dir.exists()) {
        try {
          await dir.delete(recursive: true);
        } on FileSystemException {
          // Best-effort cleanup.
        }
      }
    }
  }

  String _credentialsMessage(AgentIdentityRef cli, List<String> warnings) {
    if (warnings.contains('claude_credentials_missing') ||
        warnings.contains('codex_credentials_missing') ||
        warnings.contains('opencode_credentials_missing') ||
        warnings.contains('qoder_credentials_missing')) {
      return 'Provider credentials are not linked for ${cli.value}. '
          'Open Providers and link or import credentials for this provider.';
    }
    if (warnings.contains('claude_provider_missing') ||
        warnings.contains('codex_provider_missing') ||
        warnings.contains('opencode_provider_missing')) {
      return 'Provider configuration is missing for ${cli.value}.';
    }
    return 'Provider is not ready for headless ${cli.value}.';
  }

  Future<T?> _runtimeCapability<T extends AgentCapability>(
    AgentIdentityRef cli,
  ) async {
    final owner = _runtimeOwner;
    if (owner != null) return owner.packageCapability<T>(cli.agentId);
    return _registry.capability<T>(cli);
  }

  Future<String> _resolveEffort(
    AgentIdentityRef cli,
    String model,
    AppProviderConfig? provider,
    String requested,
  ) async {
    final cap = await _runtimeCapability<ProviderCapability>(cli);
    if (cap == null || !cap.isApplicable(model: model)) return '';
    final r = requested.trim();
    if (r.isNotEmpty) return r;
    return cap.defaultEffort(model: model, provider: provider);
  }
}
