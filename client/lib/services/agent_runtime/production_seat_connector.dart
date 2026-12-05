import 'dart:async';
import 'dart:io';

import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_headless/teampilot_agent_headless.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';

import '../../app/bootstrap/agent_runtime_composition.dart';
import '../acp/acp_frame_logger.dart';
import 'acp_frame_logging_byte_transport.dart';

abstract interface class PackageAcpRuntimeOwner {
  Future<ComposedAgentRuntime> currentRuntime();
  void registerAcpPlan(
    LaunchPlan plan,
    EnvironmentRevision environment,
    AcpConnectionOptions options,
  );
  void unregisterAcpPlan(String planDigest, EnvironmentRevision environment);
}

abstract interface class PackageTuiRuntimeOwner {
  Future<ComposedAgentRuntime> currentRuntime();
  void registerTuiPlan(
    LaunchPlan plan,
    EnvironmentRevision environment,
    TuiConnectionOptions options,
  );
  void unregisterTuiPlan(String planDigest, EnvironmentRevision environment);
}

final class HeadlessConnectionOptions {
  const HeadlessConnectionOptions({
    this.timeout,
    this.promptViaStdin = true,
    this.onHeadlessChannel,
    this.onLine,
  });

  final Duration? timeout;
  final bool promptViaStdin;
  final void Function(HeadlessSeatChannel channel)? onHeadlessChannel;
  final void Function(String line)? onLine;
}

final class HeadlessConnectionRegistry {
  final _options =
      <
        String,
        ({EnvironmentRevision environment, HeadlessConnectionOptions options})
      >{};

  void register(
    String planDigest,
    EnvironmentRevision environment,
    HeadlessConnectionOptions options,
  ) {
    _options[planDigest] = (environment: environment, options: options);
  }

  void unregister(String planDigest, EnvironmentRevision environment) {
    final current = _options[planDigest];
    if (current?.environment == environment) _options.remove(planDigest);
  }

  HeadlessConnectionOptions resolve(SeatBinding binding) {
    final current = _options[binding.launchPlanDigest];
    if (current == null || current.environment != binding.environment) {
      throw StateError(
        'No headless connection options for ${binding.launchPlanDigest}',
      );
    }
    return current.options;
  }
}

final class AcpConnectionOptions {
  const AcpConnectionOptions({
    required this.config,
    this.transport,
    this.frameLogger,
    this.onAcpChannel,
  });

  final AcpProtocolConfig config;
  final ByteTransport? transport;

  /// Taps protocol frames and agent stderr into this logger. Optional so
  /// contract-only tests can omit it; production ACP sessions always pass one.
  final AcpFrameLogger? frameLogger;
  final void Function(AcpSeatChannel channel)? onAcpChannel;
}

final class AcpConnectionRegistry {
  final _options =
      <
        String,
        ({EnvironmentRevision environment, AcpConnectionOptions options})
      >{};

  void register(
    String planDigest,
    EnvironmentRevision environment,
    AcpConnectionOptions options,
  ) {
    _options[planDigest] = (environment: environment, options: options);
  }

  void unregister(String planDigest, EnvironmentRevision environment) {
    final current = _options[planDigest];
    if (current?.environment == environment) _options.remove(planDigest);
  }

  AcpConnectionOptions resolve(SeatBinding binding) {
    final current = _options[binding.launchPlanDigest];
    if (current == null || current.environment != binding.environment) {
      throw StateError(
        'No ACP connection options for ${binding.launchPlanDigest}',
      );
    }
    return current.options;
  }
}

final class TuiConnectionOptions {
  const TuiConnectionOptions({
    required this.channel,
    required this.config,
    required this.surfaceFactory,
    required this.eventsFactory,
    this.eventDecoder = const ConservativeTuiEventDecoder(),
    this.onTuiChannel,
  });

  final ByteChannel channel;
  final TuiProtocolConfig config;
  final TuiSurface Function(ByteChannel channel) surfaceFactory;
  final Stream<TuiProtocolEvent> Function(ByteChannel channel) eventsFactory;
  final TuiEventDecoder eventDecoder;
  final void Function(TuiSeatChannel channel)? onTuiChannel;
}

final class TuiConnectionRegistry {
  final _options =
      <
        String,
        ({EnvironmentRevision environment, TuiConnectionOptions options})
      >{};

  void register(
    String planDigest,
    EnvironmentRevision environment,
    TuiConnectionOptions options,
  ) {
    _options[planDigest] = (environment: environment, options: options);
  }

  void unregister(String planDigest, EnvironmentRevision environment) {
    final current = _options[planDigest];
    if (current?.environment == environment) _options.remove(planDigest);
  }

  TuiConnectionOptions resolve(SeatBinding binding) {
    final current = _options[binding.launchPlanDigest];
    if (current == null || current.environment != binding.environment) {
      throw StateError(
        'No TUI connection options for ${binding.launchPlanDigest}',
      );
    }
    return current.options;
  }
}

final class ProductionSeatConnector implements SeatConnector {
  ProductionSeatConnector({
    required AgentRegistry registry,
    required ByteTransport transport,
    required LaunchPlanResolver launchPlanResolver,
    required PlanApplier planApplier,
    HeadlessConnectionOptions options = const HeadlessConnectionOptions(),
    HeadlessConnectionOptions Function(SeatBinding binding)? optionsResolver,
    AcpConnectionOptions Function(SeatBinding binding)? acpOptionsResolver,
    TuiConnectionOptions Function(SeatBinding binding)? tuiOptionsResolver,
  }) : _registry = registry,
       _transport = transport,
       _launchPlanResolver = launchPlanResolver,
       _planApplier = planApplier,
       _options = options,
       _optionsResolver = optionsResolver,
       _acpOptionsResolver = acpOptionsResolver,
       _tuiOptionsResolver = tuiOptionsResolver;

  final AgentRegistry _registry;
  final ByteTransport _transport;
  final LaunchPlanResolver _launchPlanResolver;
  final PlanApplier _planApplier;
  final HeadlessConnectionOptions _options;
  final HeadlessConnectionOptions Function(SeatBinding binding)?
  _optionsResolver;
  final AcpConnectionOptions Function(SeatBinding binding)? _acpOptionsResolver;
  final TuiConnectionOptions Function(SeatBinding binding)? _tuiOptionsResolver;

  @override
  Future<SeatChannel> connect(SeatBinding binding) async {
    final definition = _registry.require(binding.agentId);
    if (binding.protocol == AgentProtocol.acp) {
      if (binding.transport != ExecutionTransport.localPipe &&
          binding.transport != ExecutionTransport.sshExec) {
        throw UnsupportedError(
          'Package ACP execution requires local pipe or SSH exec transport',
        );
      }
      final capability = definition.capabilities
          .whereType<api.AcpCapability>()
          .firstOrNull;
      if (capability == null ||
          capability is! api.PackageAcpExecutionCapability) {
        throw UnsupportedError(
          '${binding.agentId.value} has no package ACP capability',
        );
      }
      final resolver = _acpOptionsResolver;
      if (resolver == null) {
        throw StateError('ACP connection options are not configured');
      }
      final options = resolver(binding);
      final baseTransport = options.transport ?? _transport;
      final frameLogger = options.frameLogger;
      final acpTransport = frameLogger == null
          ? baseTransport
          : AcpFrameLoggingByteTransport(baseTransport, frameLogger);
      final original = _launchPlanResolver.resolve(binding);
      // `launchArgCandidates` is full argv; the plan stores argv[0] separately.
      final originalArgv = [
        original.spawn.executable,
        ...original.spawn.arguments,
      ];
      final candidates = capability.launchArgCandidates(
        original.spawn.executable,
      );
      final initialIndex = candidates.indexWhere(
        (candidate) => _sameArguments(candidate, originalArgv),
      );
      var index = initialIndex < 0 ? 0 : initialIndex;
      while (index < candidates.length) {
        final arguments = candidates[index];
        final matchesOriginal = _sameArguments(arguments, originalArgv);
        final plan = matchesOriginal
            ? original
            : LaunchPlan(
                intent: original.intent,
                spawn: SpawnPlan(
                  executable: arguments.first,
                  arguments: arguments.skip(1).toList(growable: false),
                  environment: original.spawn.environment,
                  workingDirectory: original.spawn.workingDirectory,
                  channelRequirements: original.spawn.channelRequirements,
                ),
                config: original.config,
                protocol: original.protocol,
                security: original.security,
                diagnostics: original.diagnostics,
              );
        final attemptBinding = matchesOriginal
            ? binding
            : SeatBinding(
                agentId: binding.agentId,
                environment: binding.environment,
                workTarget: binding.workTarget,
                protocol: binding.protocol,
                transport: binding.transport,
                launchPlanDigest: plan.digest,
                securityPolicy: binding.securityPolicy,
                launchSnapshot: binding.launchSnapshot,
                nativeSession: binding.nativeSession,
              );
        try {
          final channel = await CompositeSeatConnector(
            transport: acpTransport,
            driver: AcpProtocolDriver(options.config),
            launchPlanResolver: _SingleLaunchPlanResolver(plan),
            planApplier: _planApplier,
          ).connect(attemptBinding);
          options.onAcpChannel?.call(channel as AcpSeatChannel);
          return channel;
        } on AcpProtocolException catch (error) {
          if (!error.flagRejected || index + 1 >= candidates.length) {
            rethrow;
          }
          index++;
        }
      }
      throw const AcpProtocolException('No ACP launch flag candidates remain');
    }
    if (binding.protocol == AgentProtocol.tui) {
      if (binding.transport != ExecutionTransport.localPty &&
          binding.transport != ExecutionTransport.sshPty) {
        throw UnsupportedError('Package TUI execution requires a PTY');
      }
      final capability = definition.capabilities
          .whereType<api.PackageTuiExecutionCapability>()
          .firstOrNull;
      if (capability == null) {
        throw UnsupportedError(
          '${binding.agentId.value} has no package TUI capability',
        );
      }
      final resolver = _tuiOptionsResolver;
      if (resolver == null) {
        throw StateError('TUI connection options are not configured');
      }
      final options = resolver(binding);
      _validateLaunchPlan(binding);
      final context = ProtocolSessionContext(
        protocol: binding.protocol,
        launchPlanDigest: binding.launchPlanDigest,
        securityPolicy: binding.securityPolicy,
        nativeSession: binding.nativeSession,
      );
      try {
        final channel =
            await TuiProtocolDriver(
                  config: options.config,
                  surfaceFactory: options.surfaceFactory,
                  eventsFactory: options.eventsFactory,
                  eventDecoder: options.eventDecoder,
                ).attach(options.channel, context)
                as TuiSeatChannel;
        options.onTuiChannel?.call(channel);
        return channel;
      } on Object catch (attachError, attachStackTrace) {
        try {
          await options.channel.close();
        } on Object {
          // Cleanup failure must not mask the original protocol attach error.
        }
        Error.throwWithStackTrace(attachError, attachStackTrace);
      }
    }
    if (binding.protocol != AgentProtocol.headless) {
      throw UnsupportedError(
        'Production seat connector has no driver for ${binding.protocol.name}',
      );
    }
    if (binding.transport != ExecutionTransport.localPipe) {
      throw UnsupportedError(
        'Package headless execution requires local pipe transport',
      );
    }
    final capability = definition.capabilities
        .whereType<api.HeadlessCapability>()
        .firstOrNull;
    if (capability == null || !capability.isSupported) {
      throw UnsupportedError(
        '${binding.agentId.value} has no headless capability',
      );
    }
    final options = _optionsResolver?.call(binding) ?? _options;
    final channel = await CompositeSeatConnector(
      transport: _transport,
      driver: HeadlessProtocolDriver(
        decoderFactory: () => _CapabilityHeadlessDecoder(capability),
        config: HeadlessProtocolConfig(
          timeout: options.timeout,
          promptViaStdin: options.promptViaStdin,
        ),
        onLine: options.onLine,
      ),
      launchPlanResolver: _launchPlanResolver,
      planApplier: _planApplier,
    ).connect(binding);
    options.onHeadlessChannel?.call(channel as HeadlessSeatChannel);
    return channel;
  }

  void _validateLaunchPlan(SeatBinding binding) {
    final plan = _launchPlanResolver.resolve(binding);
    if (plan.digest != binding.launchPlanDigest ||
        plan.intent.agentId != binding.agentId ||
        plan.intent.protocol != binding.protocol ||
        plan.intent.transport != binding.transport ||
        plan.intent.target != binding.workTarget ||
        plan.security.policy != binding.securityPolicy ||
        plan.intent.provider != binding.launchSnapshot.provider ||
        plan.intent.model != binding.launchSnapshot.model ||
        !plan.spawn.channelRequirements.requiresPty) {
      throw StateError('SeatBinding does not match LaunchPlan');
    }
  }
}

bool _sameArguments(List<String> left, List<String> right) {
  if (left.length != right.length) return false;
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) return false;
  }
  return true;
}

final class _SingleLaunchPlanResolver implements LaunchPlanResolver {
  const _SingleLaunchPlanResolver(this.plan);

  final LaunchPlan plan;

  @override
  LaunchPlan resolve(SeatBinding binding) => plan;
}

final class _CapabilityHeadlessDecoder implements HeadlessOutputDecoder {
  _CapabilityHeadlessDecoder(this._capability);

  final api.HeadlessCapability _capability;

  @override
  HeadlessOutput decode(String line) {
    final result = _capability.streamResultText(line);
    return HeadlessOutput(
      line: line,
      resultText: result,
      events: [
        if (result != null && result.isNotEmpty)
          SeatContentEvent(payload: TextDelta(result)),
      ],
    );
  }

  @override
  HeadlessResult finalize({
    required String rawStdout,
    required String stderr,
    required int exitCode,
  }) => HeadlessResult(
    text: _capability.extractText(
      ProcessResult(0, exitCode, rawStdout, stderr),
    ),
    rawStdout: rawStdout,
    stderr: stderr,
    exitCode: exitCode,
  );
}
