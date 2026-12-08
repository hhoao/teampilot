import 'dart:async';
import 'dart:convert';
import 'dart:io' show ProcessException;

import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart'
    hide TurnCompleted, TurnCancelled, TurnFailed;
import 'package:teampilot_common/teampilot_common.dart';
import 'package:uuid/uuid.dart';

import '../../app/bootstrap/agent_runtime_composition.dart';
import '../../utils/logging/logger_utils.dart';
import '../agent_runtime/acp_launch_plan.dart';
import '../agent_runtime/production_seat_connector.dart';
import 'acp_client_extensions.dart';
import 'acp_frame_logger.dart';
import 'acp_session.dart';
import 'acp_session_runtime.dart';
import 'acp_tool_bubble.dart';

/// The ACP driver can reject an `initialize` reply whose protocol version this
/// client cannot speak. Re-export it so callers of this runtime can catch the
/// failure without importing the ACP package directly.
export 'package:teampilot_agent_acp/teampilot_agent_acp.dart'
    show AcpUnsupportedProtocolVersion;

final class PackageAcpSessionRuntime
    implements
        AcpSessionRuntimeApi,
        AcpHistorySyncApi,
        AcpSessionReloadApi,
        AcpModelSwitchApi,
        AcpModeSwitchApi,
        AcpConfigOptionApi,
        AcpAvailableCommandsApi,
        AcpAgentProcessPidApi {
  PackageAcpSessionRuntime({
    required this.runtimeOwner,
    required this.logger,
    required String sessionId,
    required this.memberId,
    this.discoveredAdapterPath,
    this.transport = ExecutionTransport.localPipe,
    this.targetKind = WorkTargetKind.local,
    this.transportOverride,
    this.contentRouterFactory,
  }) : _sessionId = sessionId;

  final PackageAcpRuntimeOwner runtimeOwner;
  final AcpFrameLogger logger;
  final String _sessionId;
  final String memberId;
  final String? Function(AgentId tool)? discoveredAdapterPath;
  final ExecutionTransport transport;
  final WorkTargetKind targetKind;
  final ByteTransport? transportOverride;
  final api.AcpContentRouterFactory? contentRouterFactory;

  final _updates = _ReplayStream<AcpSessionUpdate>();
  final _permissionRequests = _ReplayStream<AgentPermissionRequest>();
  final _clientRequests = _ReplayStream<AcpPendingClientRequest>();

  ComposedAgentRuntime? _composed;
  SeatRuntime? _seat;
  AcpSeatChannel? _channel;
  api.AcpCapability? _capability;
  api.AcpContentRouter? _contentRouter;
  Future<void> _contentRouteChain = Future<void>.value();
  LaunchPlan? _plan;
  StreamSubscription<EventEnvelope>? _eventSubscription;
  StreamSubscription<AcpAuthStatus>? _authSubscription;
  SeatInteraction? _pendingPermission;
  AcpPendingClientRequest? _pendingClientRequest;
  String? _pendingClientInteractionId;
  LaunchSecurityPolicy _permissionPolicy = LaunchSecurityPolicy.fullAccess;
  AcpAuthNotice? _lastAuthNotice;
  String? _authFailureMessage;
  Completer<void>? _terminalEvent;
  bool _cancelRequested = false;
  bool _promptInFlight = false;
  bool _stopSent = false;
  bool _closing = false;
  int _startGeneration = 0;
  final _uuid = Uuid();

  /// The runtime-issued binding for the live seat, once [start] opened one.
  SeatBinding? get binding => _seat?.snapshot.binding;

  @override
  bool get isStarted => _seat?.snapshot.lifecycle == SeatLifecycleState.ready;

  @override
  String get sessionId => _seat?.snapshot.binding.nativeSession?.value ?? '';

  @override
  Stream<AcpSessionUpdate> get updates => _updates.stream;

  @override
  Stream<AgentPermissionRequest> get permissionRequests =>
      _permissionRequests.stream;

  @override
  Stream<AcpPendingClientRequest> get clientRequests => _clientRequests.stream;

  @override
  AcpAuthNotice? get lastAuthNotice => _lastAuthNotice;

  @override
  Future<int>? get agentProcessExitCode => _channel?.processExitCode;

  /// The local agent OS pid when the seat is process-backed, else null.
  ///
  /// Feeds the Resource Manager metrics registry; SSH / in-memory seats report
  /// null so they simply show no CPU/memory.
  @override
  int? get agentPid => _channel?.agentPid;

  @override
  AcpModelState? get modelState {
    final option = _channel?.modelState;
    if (option == null || option.currentValue == null) return null;
    final translator = _capability?.translator;
    return AcpModelState(
      configId: option.id,
      currentId: option.currentValue!,
      options: [
        for (final choice in option.options) _modelOption(choice, translator),
      ],
    );
  }

  AcpModelOption _modelOption(
    ConfigChoiceSnapshot choice,
    api.AcpAgentTranslator? translator,
  ) {
    final texts = translator == null
        ? (description: choice.description, creditMultiplier: null)
        : translator.translateModelChoice(
            description: choice.description,
            credits: choice.credits,
          );
    return AcpModelOption(
      id: choice.value,
      name: choice.name,
      description: texts.description,
      creditMultiplier: texts.creditMultiplier,
    );
  }

  @override
  AcpModeState? get modeState {
    final modes = _channel?.modeState;
    if (modes == null || modes.availableModes.isEmpty) return null;
    return AcpModeState(
      currentId: modes.currentModeId,
      options: [
        for (final mode in modes.availableModes)
          AcpModeOption(
            id: mode.id,
            name: mode.name,
            description: mode.description,
          ),
      ],
    );
  }

  @override
  Future<void> setMode(String modeId) async {
    final channel = _channel;
    if (channel == null) {
      throw StateError('Cannot switch mode before the ACP session is open.');
    }
    await channel.setMode(modeId);
  }

  @override
  List<AcpAvailableCommand> get availableCommands => [
    for (final command in _channel?.availableCommands ?? const [])
      AcpAvailableCommand(
        name: command.name.startsWith('/')
            ? command.name.substring(1)
            : command.name,
        description: command.description,
        inputHint: command.inputHint,
      ),
  ];

  @override
  Future<void> start({
    required AgentId tool,
    required String executable,
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv = const {},
    List<acpd.McpServer> mcpServers = const [],
    LaunchSecurityPolicy permissionPolicy = LaunchSecurityPolicy.fullAccess,
    String? resumeSessionId,
    List<String> additionalDirectories = const [],
  }) async {
    if (_seat != null || _closing) {
      throw StateError('Package ACP session already has an open seat');
    }
    final generation = ++_startGeneration;
    _permissionPolicy = permissionPolicy;
    _authFailureMessage = null;
    _terminalEvent = Completer<void>();
    _cancelRequested = false;
    _promptInFlight = false;
    _stopSent = false;
    _lastAuthNotice = null;
    _pendingPermission = null;
    _updates.clear();
    _permissionRequests.clear();
    _clientRequests.clear();

    final composed = await runtimeOwner.currentRuntime();
    if (generation != _startGeneration || _closing) return;
    final environment = composed.environment;
    final agentId = AgentId(tool.value);
    final capability = composed.runtime.registry
        .require(agentId)
        .capabilities
        .whereType<api.AcpCapability>()
        .firstOrNull;
    if (capability == null ||
        capability is! api.PackageAcpExecutionCapability) {
      throw UnsupportedError('${tool.value} has no package ACP capability');
    }
    _composed = composed;
    _capability = capability;
    final launchesSeparateAdapter = composed.runtime.registry
        .require(agentId)
        .capabilities
        .whereType<api.AcpSettingsCapability>()
        .any((settings) => settings.usesSeparateAdapter);
    try {
      final fileSystem = composed.services
          .require<AgentPlatformServices>()
          .fileSystem;
      // A fresh session's tool dir does not exist yet, while the launch plan
      // refuses a work root that is missing. Create it on the plane the plan
      // applies to before building the plan.
      final toolDirStat = await fileSystem.stat(sessionToolDir);
      if (!toolDirStat.exists) {
        await fileSystem.ensureDir(sessionToolDir);
      }
      final plan =
          await AcpLaunchPlanBuilder(
            registry: composed.runtime.registry,
            fileSystem: fileSystem,
            launchPermissionPolicy: const LocalLaunchPermissionPolicy(),
            discoveredAdapterPath: discoveredAdapterPath == null
                ? null
                : () => discoveredAdapterPath!(tool),
          ).build(
            capability: capability,
            environment: environment,
            agentId: agentId,
            sessionId: _sessionId,
            memberId: memberId,
            executable: executable,
            sessionToolDir: sessionToolDir,
            workingDirectory: workingDirectory,
            baseEnv: baseEnv,
            securityPolicy: permissionPolicy,
            resumeSessionId: resumeSessionId,
            transport: transport,
            targetKind: targetKind,
          );
      if (generation != _startGeneration || _closing) return;
      _plan = plan;
      final config = AcpProtocolConfig(
        sessionCwd: workingDirectory,
        // An agent that cannot work outside its cwd rejects the whole
        // `session/new` when `additionalDirectories` is present, so drop the
        // field instead of forwarding directories it never asked for.
        additionalDirectories: capability.supportsAdditionalDirectories
            ? additionalDirectories
            : const [],
        mcpServers: capability.forwardSessionNewMcpServers
            ? mcpServers
            : const [],
        sessionMeta: capability.sessionNewMeta(plan.spawn.environment),
        authenticateMethodId: await capability.resolveAuthenticateMethodId(
          plan.spawn.environment,
        ),
        requestTimeout: capability.startupTimeout,
        suppressBootstrapUpdates: true,
        supportsInPlaceSessionLoad: capability.supportsInPlaceSessionLoad,
        clientCapabilitiesMeta: capability.translator.clientCapabilitiesMeta,
        clientCapabilitiesExtensions:
            capability.translator.clientCapabilitiesExtensions,
        blockingClientMethods: capability.translator.blockingClientMethods,
        notificationClientMethods:
            capability.translator.notificationClientMethods,
        translateStopMeta: (reason, meta) => capability.translator
            .translateStopMeta(acpd.StopReason.fromJson(reason), meta),
        translateStopError: (error, {required suppressAbort}) => capability
            .translator
            .translateStopError(error, suppressAbort: suppressAbort),
        isAuthRequiredStop: (message) => message == api.acpStopAuthRequired,
        translateOutOfTurnRunEnd: capability.translator.reportsOutOfTurnRunEnd
            ? (update) => capability.translator
                  .translateOutOfTurnRunEnd(update)
                  ?.toJson()
            : null,
        decodeHistoryReplayMarker:
            capability.translator.decodeHistoryReplayMarker,
        translatePrivateSessionUpdate:
            capability.translator.translatePrivateSessionUpdate,
        routeSessionUpdate: capability.translator.routeSessionUpdate,
        encodeClientRequestCancelled: () => const {
          'outcome': {'outcome': 'cancelled'},
        },
        decodeClientRequest: _decodeClientRequest,
        encodeClientRequestResponse: _encodeClientRequestResponse,
        encodeClientNotificationAck: (method, params) =>
            encodeCursorNotificationAck(method, params),
        decodeClientNotification: (method, params) => [
          SeatContentEvent(
            payload: ClientNotification(method: method, params: params),
          ),
        ],
        encodePermissionResponse:
            capability.translator.encodePermissionResponse,
      );
      if (generation != _startGeneration || _closing) return;
      runtimeOwner.registerAcpPlan(
        plan,
        environment,
        AcpConnectionOptions(
          config: config,
          transport: transportOverride,
          frameLogger: logger,
          onAcpChannel: (value) => _bindChannel(value, generation),
        ),
      );
      final seatRef = SeatRef(sessionId: _sessionId, memberId: memberId);
      final seat = composed.runtime.createSeat(
        SeatBinding(
          agentId: agentId,
          environment: environment,
          workTarget: plan.intent.target,
          protocol: plan.intent.protocol,
          transport: plan.intent.transport,
          launchPlanDigest: plan.digest,
          securityPolicy: plan.security.policy,
          nativeSession: plan.intent.resume?.nativeSession,
          launchSnapshot: SeatLaunchSnapshot(
            agentId: agentId,
            flavorId: agentId.value,
            provider: plan.intent.provider,
            model: plan.intent.model,
            security: plan.intent.security,
          ),
        ),
        seatRef,
      );
      _seat = seat;
      _eventSubscription = composed.publisher.events.listen(
        (envelope) {
          if (envelope.seat.sessionId == seatRef.sessionId &&
              envelope.seat.memberId == seatRef.memberId &&
              generation == _startGeneration) {
            _onEvent(envelope.payload, generation);
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          AppLogger.instance.e(
            '[package-acp] seat event stream failed',
            error: error,
            stackTrace: stackTrace,
          );
        },
      );
      try {
        await seat.start();
      } on ProcessException catch (error) {
        // A separate-adapter CLI spawns the adapter, never the CLI itself, so
        // any local spawn failure is the adapter binary being unavailable.
        if (targetKind == WorkTargetKind.local && launchesSeparateAdapter) {
          throw AcpAdapterMissingException(error.executable);
        }
        rethrow;
      }
      await _waitForOpen(seat, capability.startupTimeout);
      if (generation != _startGeneration || _closing) return;
      final factory = contentRouterFactory;
      if (factory != null) {
        final router = factory(
          sessionToolDir: sessionToolDir,
          sessionId: sessionId,
          workingDirectory: workingDirectory,
        );
        if (router != null) {
          _contentRouter = router;
          _contentRouteChain = Future<void>.value();
          await router.start();
        }
      }
    } on Object {
      await _releaseSeat();
      rethrow;
    }
  }

  void _bindChannel(AcpSeatChannel channel, int generation) {
    if (generation != _startGeneration || _closing) return;
    final previousAuthSubscription = _authSubscription;
    _authSubscription = null;
    unawaited(previousAuthSubscription?.cancel() ?? Future<void>.value());
    _channel = channel;
    channel.setPermissionPolicy(_permissionPolicy);
    _authSubscription = channel.authStatusChanges.listen(_onAuthStatus);
    _onAuthStatus(channel.lastAuthStatus);
    unawaited(
      channel.processExitCode.then((code) {
        if (generation != _startGeneration ||
            !identical(_channel, channel) ||
            !_promptInFlight ||
            _stopSent) {
          return;
        }
        _stopSent = true;
        _routeContent(
          TurnFailed(
            deliveryId: '',
            message: 'ACP process exited with code $code',
          ),
          generation,
        );
      }),
    );
  }

  Future<void> _waitForOpen(SeatRuntime seat, Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final snapshot = seat.snapshot;
      if (snapshot.lifecycle == SeatLifecycleState.ready) return;
      if (_authFailureMessage != null) {
        throw acpd.RpcError(
          code: acpd.ErrorCode.authRequired.code,
          message: 'ACP authentication required',
        );
      }
      if (snapshot.lifecycle == SeatLifecycleState.failed ||
          snapshot.lifecycle == SeatLifecycleState.ended) {
        // AuthRequired is journaled before SessionEnded. Wait for that typed
        // terminal event so a slow journal cannot race the lifecycle snapshot
        // and turn an auth failure into an unrelated StateError.
        final terminal = _terminalEvent;
        if (terminal != null && !terminal.isCompleted) {
          final remaining = deadline.difference(DateTime.now());
          if (remaining <= Duration.zero) break;
          await terminal.future.timeout(remaining);
        }
        if (_authFailureMessage != null) {
          throw acpd.RpcError(
            code: acpd.ErrorCode.authRequired.code,
            message: 'ACP authentication required',
          );
        }
        throw StateError(
          snapshot.error ?? 'ACP seat ended before it was ready',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    throw TimeoutException('ACP session did not become ready', timeout);
  }

  void _onAuthStatus(AcpAuthStatus? auth) {
    if (auth == null || auth.loggedIn == null) return;
    final notice = AcpAuthNotice(
      loggedIn: auth.loggedIn!,
      message: auth.message,
    );
    if (_lastAuthNotice == notice) return;
    _lastAuthNotice = notice;
    _updates.add(notice);
  }

  void _onEvent(AgentEvent event, int generation) {
    if (event is TurnCompleted ||
        event is TurnCancelled ||
        event is TurnFailed) {
      _stopSent = true;
    }
    _routeContent(event, generation);
    switch (event) {
      case PermissionRequested(:final interaction):
        _pendingPermission = interaction;
        _permissionRequests.add(
          AgentPermissionRequest(
            id: interaction.id,
            description: interaction.title,
            always: [
              for (final option in interaction.options)
                if (option.kind == SeatInteractionOptionKind.allowAlways)
                  AgentPermissionAlwaysOption(
                    label: option.label,
                    payload: option.id,
                  ),
            ],
            sessionID: sessionId,
            toolCallID: interaction.id,
          ),
        );
      case QuestionRequested(:final interaction):
      case PlanRequested(:final interaction):
        final method = interaction.payload['method'];
        final pending = method is String
            ? parseCursorBlockingRequest(method, interaction.payload)
            : null;
        if (pending != null) {
          _pendingClientRequest = pending;
          _pendingClientInteractionId = interaction.id;
          _clientRequests.add(pending);
        }
      case InteractionResolved(:final interactionId):
        if (_pendingPermission?.id == interactionId) _pendingPermission = null;
        if (_pendingClientInteractionId == interactionId) {
          _pendingClientRequest = null;
          _pendingClientInteractionId = null;
        }
      case AuthRequired(:final message):
        _authFailureMessage = message;
      case TurnCompleted():
        _cancelRequested = false;
      case TurnCancelled():
        _cancelRequested = false;
      case TurnFailed():
        _cancelRequested = false;
      case SessionEnded(:final reason):
        _pendingPermission = null;
        final terminal = _terminalEvent;
        if (terminal != null && !terminal.isCompleted) terminal.complete();
        if (_promptInFlight && !_stopSent) {
          _stopSent = true;
          _routeContent(
            TurnFailed(
              deliveryId: '',
              message: _authFailureMessage ?? reason ?? 'ACP session ended',
            ),
            generation,
          );
        }
      default:
        break;
    }
  }

  void _routeContent(AgentEvent event, int generation) {
    final router = _contentRouter;
    if (router == null) {
      _updates.addAll(_contentUpdates(event));
      return;
    }
    _contentRouteChain = _contentRouteChain.then((_) async {
      try {
        final routed = await router.route(event);
        if (generation == _startGeneration && !_closing) {
          for (final value in routed) {
            _updates.addAll(_contentUpdates(value));
          }
        }
      } on Object catch (error, stackTrace) {
        AppLogger.instance.e(
          '[package-acp] content routing failed',
          error: error,
          stackTrace: stackTrace,
        );
        if (generation == _startGeneration &&
            !_closing &&
            event is! TextDelta &&
            event is! ReasoningDelta &&
            event is! ToolStarted &&
            event is! ToolUpdated &&
            event is! ToolCompleted) {
          _updates.addAll(_contentUpdates(event));
        }
      }
    });
  }

  List<AcpSessionUpdate> _contentUpdates(AgentEvent event) => switch (event) {
    TextDelta(:final text) => [
      AcpMessageChunk(role: AcpRole.assistant, content: text, isThought: false),
    ],
    UserTextDelta(:final text) => [
      AcpMessageChunk(role: AcpRole.user, content: text, isThought: false),
    ],
    CompactionUpdated(
      :final compactionId,
      :final status,
      :final summary,
      :final error,
    ) =>
      [
        AcpCompactionUpdate(
          compactionId: compactionId,
          status: _compactionStatus(status),
          summary: summary,
          error: error,
        ),
      ],
    CompactionSummaryDelta(:final compactionId, :final text) => [
      AcpCompactionUpdate(compactionId: compactionId, summaryAppend: text),
    ],
    OutOfTurnRunEnded(:final reason) => [
      AcpOutOfTurnStop(kind: _stopKind(reason)),
    ],
    ClientNotification(:final method, :final params) => [
      if (handleCursorNotification(method, params) case final update?) update,
    ],
    ReasoningDelta(:final text) => [
      AcpMessageChunk(role: AcpRole.assistant, content: text, isThought: true),
    ],
    ToolStarted(:final tool) || ToolUpdated(:final tool) => [_toolUpdate(tool)],
    ToolCompleted(:final toolCallId, :final result, :final snapshot) => [
      AcpToolCallUpdate(
        toolCallId: toolCallId,
        toolName: snapshot?.name,
        title: snapshot?.title,
        status: AcpToolCallStatus.completed,
        args: snapshot == null
            ? null
            : acpToolArgsFromInput(
                name: snapshot.name,
                inputText: snapshot.inputText,
              ),
        result: _decodeResult(result),
        background: _isBackground(snapshot?.inputText, snapshot?.outputText),
        subagentSessionId: snapshot?.subagentSessionId,
        kind: _toolKind(snapshot?.kind),
        locations: _toolLocations(snapshot?.locations),
        diffs: [
          for (final diff in snapshot?.diffs ?? const <ToolDiffSnapshot>[])
            AcpToolDiff(
              path: diff.path,
              newText: diff.newText,
              oldText: diff.oldText,
            ),
        ],
      ),
    ],
    PlanUpdated(:final entries) => [
      AcpPlan(
        entries: [
          for (final entry in entries)
            AcpPlanEntry(
              content: entry.content,
              priority: switch (entry.priority) {
                PlanEntryPriority.high => AcpPlanEntryPriority.high,
                PlanEntryPriority.medium => AcpPlanEntryPriority.medium,
                PlanEntryPriority.low => AcpPlanEntryPriority.low,
              },
              status: switch (entry.status) {
                PlanEntryStatus.pending => AcpPlanEntryStatus.pending,
                PlanEntryStatus.inProgress => AcpPlanEntryStatus.inProgress,
                PlanEntryStatus.completed => AcpPlanEntryStatus.completed,
              },
            ),
        ],
      ),
    ],
    UsageUpdated(:final usage) => [
      AcpUsageUpdate(
        used: usage.totalTokens,
        size: usage.contextWindowTokens,
        cost: usage.cost == null || usage.currency == null
            ? null
            : acpd.Cost(
                amount: usage.cost!.toDouble(),
                currency: usage.currency!,
              ),
      ),
    ],
    AvailableCommandsUpdated(:final commands) => [
      if (commands.isNotEmpty)
        AcpAvailableCommandsUpdate([
          for (final command in commands)
            AcpAvailableCommand(
              name: command.name.startsWith('/')
                  ? command.name.substring(1)
                  : command.name,
              description: command.description,
              inputHint: command.inputHint,
            ),
        ]),
    ],
    ConfigOptionsUpdated() => [
      AcpModelStateUpdate(state: modelState),
      AcpConfigOptionsUpdate(configOptions),
    ],
    CurrentModeUpdated() => [AcpModeStateUpdate(state: modeState)],
    TurnCompleted(:final stopReason) => [AcpStop(kind: _stopKind(stopReason))],
    TurnCancelled() => [const AcpStop(kind: AcpStopKind.cancelled)],
    TurnFailed(:final message) => _failedStop(message),
    _ => const [],
  };

  SeatInteraction? _decodeClientRequest(
    String method,
    Map<String, Object?> params,
  ) {
    final pending = parseCursorBlockingRequest(method, params);
    if (pending == null) return null;
    final id = pending is AcpPendingAsk
        ? pending.toolCallId
        : (pending as AcpPendingPlan).toolCallId;
    return SeatInteraction(
      id: id.isEmpty ? method : id,
      kind: pending is AcpPendingAsk
          ? SeatInteractionKind.question
          : SeatInteractionKind.plan,
      title: pending is AcpPendingAsk
          ? 'Agent question'
          : ((pending as AcpPendingPlan).name ?? 'Agent plan'),
      options: const [],
      payload: {'method': method, ...params},
    );
  }

  Map<String, Object?> _encodeClientRequestResponse(
    String method,
    SeatInteraction interaction,
    SeatInteractionResponse response,
  ) {
    final payload = response.payload;
    if (payload['cancelled'] == true) {
      return const {
        'outcome': {'outcome': 'cancelled'},
      };
    }
    if (method == cursorCreatePlanMethod) {
      return {
        'outcome': {
          'outcome': payload['accepted'] == true ? 'accepted' : 'rejected',
          if (payload['reason'] is String)
            'reason': payload['reason'] as String,
        },
      };
    }
    if (payload['skipped'] == true) {
      return const {
        'outcome': {'outcome': 'skipped'},
      };
    }
    return {
      'outcome': {
        'outcome': 'answered',
        'answers': payload['answers'] ?? const [],
      },
    };
  }

  AcpCompactionStatus _compactionStatus(CompactionStatus status) =>
      switch (status) {
        CompactionStatus.inProgress => AcpCompactionStatus.inProgress,
        CompactionStatus.completed => AcpCompactionStatus.completed,
        CompactionStatus.failed => AcpCompactionStatus.failed,
        CompactionStatus.cancelled => AcpCompactionStatus.cancelled,
        CompactionStatus.other => AcpCompactionStatus.other,
      };

  AcpStopKind _stopKind(String? reason) => switch (reason) {
    null || 'end_turn' => AcpStopKind.endTurn,
    'max_tokens' || 'max_turn_requests' => AcpStopKind.maxTokens,
    'cancelled' => AcpStopKind.cancelled,
    _ => AcpStopKind.aborted,
  };

  List<AcpSessionUpdate> _failedStop(String message) {
    final authFailure = _authFailureMessage;
    if (authFailure != null) {
      return [AcpStop(kind: AcpStopKind.authRequired, message: authFailure)];
    }
    final translated = _capability?.translator.translateStopError(
      message,
      suppressAbort: _cancelRequested,
    );
    return [
      AcpStop(
        kind: translated == api.acpStopCancelled
            ? AcpStopKind.cancelled
            : AcpStopKind.error,
        message: translated == api.acpStopCancelled
            ? null
            : translated ?? message,
      ),
    ];
  }

  AcpToolCallUpdate _toolUpdate(ToolCallSnapshot tool) => AcpToolCallUpdate(
    toolCallId: tool.id,
    toolName: tool.name,
    title: tool.title,
    status: switch (tool.status) {
      ToolCallStatus.pending => AcpToolCallStatus.pending,
      ToolCallStatus.running => AcpToolCallStatus.inProgress,
      ToolCallStatus.completed => AcpToolCallStatus.completed,
      ToolCallStatus.failed => AcpToolCallStatus.failed,
      ToolCallStatus.cancelled => AcpToolCallStatus.failed,
    },
    args: acpToolArgsFromInput(name: tool.name, inputText: tool.inputText),
    result: _decodeResult(tool.outputText),
    background: _isBackground(tool.inputText, tool.outputText),
    subagentSessionId: tool.subagentSessionId,
    kind: _toolKind(tool.kind),
    locations: _toolLocations(tool.locations),
    diffs: [
      for (final diff in tool.diffs)
        AcpToolDiff(
          path: diff.path,
          newText: diff.newText,
          oldText: diff.oldText,
        ),
    ],
  );

  AcpToolKind? _toolKind(ToolCallKind? kind) => switch (kind) {
    ToolCallKind.read => AcpToolKind.read,
    ToolCallKind.edit => AcpToolKind.edit,
    ToolCallKind.delete => AcpToolKind.delete,
    ToolCallKind.move => AcpToolKind.move,
    ToolCallKind.search => AcpToolKind.search,
    ToolCallKind.execute => AcpToolKind.execute,
    ToolCallKind.think => AcpToolKind.think,
    ToolCallKind.fetch => AcpToolKind.fetch,
    ToolCallKind.switchMode => AcpToolKind.switchMode,
    ToolCallKind.other => AcpToolKind.other,
    null => null,
  };

  List<AcpToolLocation> _toolLocations(List<ToolLocationSnapshot>? locations) {
    if (locations == null || locations.isEmpty) return const [];
    return [
      for (final location in locations)
        AcpToolLocation(path: location.path, line: location.line),
    ];
  }

  Map<String, Object?>? _decodeObject(String? text) {
    if (text == null) return null;
    try {
      final value = jsonDecode(text);
      return value is Map<String, Object?> ? value : null;
    } on FormatException {
      return null;
    }
  }

  Object? _decodeResult(String? text) {
    if (text == null) return null;
    try {
      final value = jsonDecode(text);
      if (value is Map && value['text'] is String) return value['text'];
      return value;
    } on FormatException {
      return text;
    }
  }

  bool _isBackground(String? input, String? output) {
    for (final text in [input, output]) {
      final value = _decodeObject(text);
      if (value == null) continue;
      if (value['background'] == true ||
          value['run_in_background'] == true ||
          value['isBackground'] == true) {
        return true;
      }
      final blockUntilMs = value['block_until_ms'];
      if (blockUntilMs is num && blockUntilMs <= 0) return true;
    }
    return false;
  }

  @override
  Future<void> prompt(String text) async {
    final seat = _seat;
    if (seat == null || !isStarted) {
      throw StateError('Package ACP session is not ready');
    }
    _cancelRequested = false;
    _promptInFlight = true;
    _stopSent = false;
    try {
      await seat.submitPrompt(
        PromptRequest(
          seat: SeatRef(sessionId: _sessionId, memberId: memberId),
          text: text,
          idempotencyKey: _uuid.v4(),
        ),
      );
    } finally {
      _promptInFlight = false;
    }
  }

  @override
  Future<AgentPermissionReplyKind?> answerPermission(
    AgentPermissionReplyKind reply, {
    AgentPermissionAlwaysOption? always,
  }) async {
    final interaction = _pendingPermission;
    final seat = _seat;
    final composed = _composed;
    if (interaction == null || seat == null || composed == null) return null;
    final optionId = switch (reply) {
      AgentPermissionReplyKind.allowOnce => _optionId(
        interaction,
        SeatInteractionOptionKind.allowOnce,
      ),
      AgentPermissionReplyKind.always =>
        always?.payload is String
            ? always!.payload as String
            : _optionId(interaction, SeatInteractionOptionKind.allowAlways),
      AgentPermissionReplyKind.reject => null,
    };
    await composed.runtime.respond(
      EventSeatRef(sessionId: _sessionId, memberId: memberId),
      SeatInteractionResponse(
        interactionId: interaction.id,
        payload: optionId == null
            ? const {'cancelled': true}
            : {'optionId': optionId},
      ),
    );
    _pendingPermission = null;
    return reply;
  }

  String? _optionId(
    SeatInteraction interaction,
    SeatInteractionOptionKind kind,
  ) {
    for (final option in interaction.options) {
      if (option.kind == kind) return option.id;
    }
    return null;
  }

  @override
  Future<void> answerAsk(AcpAskHoldReply reply) async {
    final pending = _pendingClientRequest;
    if (pending is! AcpPendingAsk) return;
    final payload = <String, Object?>{
      if (reply.cancelled) 'cancelled': true,
      if (reply.skipped) 'skipped': true,
      if (!reply.cancelled && !reply.skipped)
        'answers': [
          for (var i = 0; i < pending.questions.length; i++)
            {
              'questionId': pending.questions[i].id ?? 'q$i',
              'selectedOptionIds': i < (reply.submission?.answers.length ?? 0)
                  ? reply.submission!.answers[i]
                  : const [],
            },
        ],
    };
    await _respondClientRequest(
      _pendingClientInteractionId ?? pending.toolCallId,
      payload,
    );
  }

  @override
  Future<void> answerPlan(AcpPlanHoldReply reply) async {
    final pending = _pendingClientRequest;
    if (pending is! AcpPendingPlan) return;
    await _respondClientRequest(
      _pendingClientInteractionId ?? pending.toolCallId,
      {
        if (reply.cancelled) 'cancelled': true,
        if (reply.rejected) 'reason': reply.reason,
        'accepted': !reply.cancelled && !reply.rejected,
      },
    );
  }

  Future<void> _respondClientRequest(
    String interactionId,
    Map<String, Object?> payload,
  ) async {
    final composed = _composed;
    if (composed == null) return;
    await composed.runtime.respond(
      EventSeatRef(sessionId: _sessionId, memberId: memberId),
      SeatInteractionResponse(interactionId: interactionId, payload: payload),
    );
    _pendingClientRequest = null;
  }

  @override
  void setPermissionPolicy(LaunchSecurityPolicy policy) {
    _permissionPolicy = policy;
    _channel?.setPermissionPolicy(policy);
  }

  @override
  Future<void> setModel(String modelId) async {
    final channel = _channel;
    if (channel == null) {
      throw StateError('Cannot switch model before the ACP session is open.');
    }
    await channel.setModel(modelId);
  }

  @override
  List<AcpConfigOption> get configOptions {
    final options = _channel?.configOptions;
    if (options == null) return const [];
    // The model selector has its own chip; never duplicate it as a generic
    // option. Comparing ids keeps the model predicate in one place.
    final modelId = _channel?.modelState?.id;
    // Adapters that report `sessionModeState` usually also expose a `mode`
    // config option carrying the same list (Claude: "Permission Mode",
    // CodeBuddy: same). The mode chip is the single control, so drop the
    // duplicate — but only when the agent actually advertises modes, so an
    // adapter that only speaks config options keeps its control.
    final modeOwned = (_channel?.modeState?.availableModes.length ?? 0) >= 2;
    return [
      for (final option in options)
        if (option.id != modelId &&
            !(modeOwned && _isModeConfigOption(option)) &&
            _isSupportedConfigOption(option))
          _configOption(option),
    ];
  }

  /// True when [option] is the config-option twin of `sessionModeState`.
  ///
  /// `mode` is one of ACP's reserved categories, so this reads the protocol's
  /// own label instead of guessing an agent's option id.
  static bool _isModeConfigOption(ConfigOptionSnapshot option) =>
      acpConfigCategoryOf(option.category) == AcpConfigCategory.mode;

  /// Selects with at least two choices and booleans are the only shapes the
  /// composer can render; other types stay invisible instead of showing a dead
  /// chip.
  static bool _isSupportedConfigOption(ConfigOptionSnapshot option) =>
      option.type == 'boolean' ||
      (option.type == 'select' && option.options.length >= 2);

  static AcpConfigOption _configOption(ConfigOptionSnapshot option) {
    final isBoolean = option.type == 'boolean';
    return AcpConfigOption(
      id: option.id,
      name: option.name,
      description: option.description,
      category: acpConfigCategoryOf(option.category),
      isBoolean: isBoolean,
      currentValue: isBoolean ? null : option.currentValue,
      currentBoolean: isBoolean ? option.currentBoolean : null,
      choices: isBoolean
          ? const []
          : [
              for (final choice in option.options)
                AcpConfigChoice(
                  value: choice.value,
                  name: choice.name,
                  description: choice.description,
                ),
            ],
    );
  }

  @override
  Future<void> setConfigOption(String configId, String value) async {
    final channel = _channel;
    if (channel == null) {
      throw StateError(
        'Cannot set a config option before the ACP session is open.',
      );
    }
    await channel.setConfigOption(configId, value);
  }

  @override
  Future<void> setBooleanConfigOption(String configId, bool value) async {
    final channel = _channel;
    if (channel == null) {
      throw StateError(
        'Cannot set a config option before the ACP session is open.',
      );
    }
    await channel.setBooleanConfigOption(configId, value);
  }

  @override
  Future<List<AcpSessionUpdate>> loadHistory() async {
    final channel = _channel;
    if (channel == null || !(_capability?.supportsInPlaceSessionLoad ?? true)) {
      return const [];
    }
    final events = await channel.loadHistory();
    return [for (final event in events) ..._contentUpdates(event.payload)];
  }

  @override
  bool get supportsSessionReload => _channel?.canSwitchSession ?? false;

  @override
  Future<List<AcpSessionUpdate>> reloadSession(String nativeSessionId) async {
    final channel = _channel;
    if (channel == null || _closing) {
      throw StateError('Package ACP session is not open');
    }
    if (!channel.canSwitchSession) {
      throw StateError('This agent cannot switch sessions in place.');
    }
    if (_promptInFlight) {
      throw StateError('Cannot switch ACP sessions during a prompt turn.');
    }
    final events = await channel.switchSession(nativeSessionId);
    return [for (final event in events) ..._contentUpdates(event.payload)];
  }

  @override
  void cancel() {
    final seat = _seat;
    final receipt = seat?.snapshot.activeDelivery;
    if (seat == null || receipt == null) return;
    _cancelRequested = true;
    unawaited(seat.cancel(receipt));
  }

  @override
  Future<void> close() async {
    if (_closing) return;
    _closing = true;
    _startGeneration++;
    final terminal = _terminalEvent;
    if (terminal != null && !terminal.isCompleted) terminal.complete();
    try {
      await _releaseSeat();
    } finally {
      await _eventSubscription?.cancel();
      _eventSubscription = null;
      _composed = null;
      _seat = null;
      _channel = null;
      _capability = null;
      _plan = null;
      _pendingPermission = null;
      _terminalEvent = null;
      await _updates.close();
      await _permissionRequests.close();
      await _clientRequests.close();
      _closing = false;
    }
  }

  Future<void> _releaseSeat() async {
    final plan = _plan;
    final composed = _composed;
    final seat = _seat;
    _seat = null;
    _channel = null;
    await _eventSubscription?.cancel();
    _eventSubscription = null;
    await _authSubscription?.cancel();
    _authSubscription = null;
    await _contentRouteChain;
    final router = _contentRouter;
    _contentRouter = null;
    await router?.close();
    try {
      if (seat != null && composed != null) {
        await composed.runtime.closeSeat(
          SeatRef(sessionId: _sessionId, memberId: memberId),
        );
      }
    } finally {
      if (plan != null) {
        runtimeOwner.unregisterAcpPlan(plan.digest, composed!.environment);
      }
      _plan = null;
      _composed = null;
      _capability = null;
    }
  }
}

final class _ReplayStream<T> {
  _ReplayStream() {
    _controller = StreamController<T>.broadcast(
      onListen: _flush,
      onCancel: _onCancel,
    );
  }

  late final StreamController<T> _controller;
  final _pending = <T>[];
  int _listeners = 0;

  Stream<T> get stream => _controller.stream;

  void add(T value) {
    if (_controller.isClosed) return;
    if (_listeners == 0) {
      _pending.add(value);
    } else {
      _controller.add(value);
    }
  }

  void addAll(Iterable<T> values) {
    if (_controller.isClosed) return;
    if (_listeners == 0) {
      _pending.addAll(values);
    } else {
      for (final value in values) {
        _controller.add(value);
      }
    }
  }

  void clear() => _pending.clear();

  void _flush() {
    _listeners++;
    final values = List<T>.of(_pending);
    _pending.clear();
    for (final value in values) {
      if (!_controller.isClosed) _controller.add(value);
    }
  }

  void _onCancel() {
    if (_listeners > 0) _listeners--;
  }

  Future<void> close() async {
    await _controller.close();
  }
}
