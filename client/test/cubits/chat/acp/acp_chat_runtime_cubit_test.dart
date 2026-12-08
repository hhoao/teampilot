import 'dart:async';
import 'dart:convert';

import 'package:acpd/acpd.dart' as acpd;
import 'package:ai_message_core/ai_message_core.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/agent_attention_cubit.dart';
import 'package:teampilot/cubits/session/acp/acp_chat_runtime_cubit.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show ToolDiffSnapshot;
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart'
    show AcpUnsupportedProtocolVersion;
import 'package:teampilot/services/acp/acp_agent_session_store.dart';
import 'package:teampilot/models/acp_session_selection.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/services/acp/acp_chat_strings.dart';
import 'package:teampilot/services/acp/acp_edit_hunk.dart';
import 'package:teampilot/services/acp/acp_chat_transcript.dart';
import 'package:teampilot/services/acp/acp_chat_transcript_replay.dart';
import 'package:teampilot/services/acp/acp_client_extensions.dart';
import 'package:teampilot/services/acp/acp_session.dart';
import 'package:teampilot/services/acp/acp_session_runtime.dart';
import 'package:teampilot/services/acp/acp_tool_bubble.dart';
import 'package:teampilot_agent_cursor/teampilot_agent_cursor.dart';
import 'package:teampilot_agent_grok/teampilot_agent_grok.dart';
import 'package:teampilot_agent_qoder/teampilot_agent_qoder.dart';
import 'package:teampilot/services/cli/tasks/cli_task_board.dart';
import 'package:teampilot/services/session_sync/session_content_stream_bus.dart';

import '../../../support/in_memory_filesystem.dart';

class _InTurnSamplingAttention implements AgentAttentionPort {
  _InTurnSamplingAttention({required this.inTurn, required this.onDone});

  final bool Function() inTurn;
  final void Function(bool inTurn) onDone;

  @override
  void applyEvent({
    required String sessionId,
    required String memberId,
    required AgentStatusEvent event,
    required bool skipPermissions,
  }) {
    if (event.state == AgentSeatAttention.done) {
      onDone(inTurn());
    }
  }

  @override
  void clearSeat({required String sessionId, required String memberId}) {}

  @override
  void clearSession(String sessionId) {}
}

class _RecordingAttention implements AgentAttentionPort {
  final memberIds = <String>[];

  @override
  void applyEvent({
    required String sessionId,
    required String memberId,
    required AgentStatusEvent event,
    required bool skipPermissions,
  }) {
    memberIds.add(memberId);
  }

  @override
  void clearSeat({required String sessionId, required String memberId}) {}

  @override
  void clearSession(String sessionId) {}
}

/// Records the background keep-alive lease the ACP cubit holds while it watches
/// an out-of-turn shell task.
class _RecordingSeatLeases implements SeatBackgroundLeasePort {
  final acquires =
      <({String sessionId, String memberId, String leaseId, String? label})>[];
  final releases = <({String sessionId, String memberId, String leaseId})>[];

  @override
  void acquireBackgroundTask({
    required String sessionId,
    required String memberId,
    required String leaseId,
    required DateTime acquiredAt,
    String? label,
  }) {
    acquires.add((
      sessionId: sessionId,
      memberId: memberId,
      leaseId: leaseId,
      label: label,
    ));
  }

  @override
  void releaseBackgroundTask({
    required String sessionId,
    required String memberId,
    required String leaseId,
  }) {
    releases.add((sessionId: sessionId, memberId: memberId, leaseId: leaseId));
  }
}

/// Records the incremental transcript reads of the out-of-turn watch.
class _FakeBackgroundTranscript implements AcpBackgroundTranscriptSource {
  AcpBackgroundTranscriptResult? result =
      AcpBackgroundTranscriptResult.unchanged;
  int refreshes = 0;

  @override
  Future<AcpBackgroundTranscriptResult?> refresh() async {
    refreshes++;
    return result;
  }
}

/// Answers the out-of-turn liveness probe on demand.
class _FakeLivenessProbe implements AcpBackgroundLivenessProbe {
  _FakeLivenessProbe([this.verdict = AcpBackgroundLiveness.running]);

  AcpBackgroundLiveness verdict;
  DateTime? since;
  int probes = 0;

  @override
  Future<AcpBackgroundLiveness> probe({DateTime? since}) async {
    probes++;
    this.since = since;
    return verdict;
  }
}

/// All-stub [AcpSessionRuntimeApi] for cubit tests.
class _FakeAcpRuntime
    implements
        AcpSessionRuntimeApi,
        AcpHistorySyncApi,
        AcpModelSwitchApi,
        AcpModeSwitchApi,
        AcpAvailableCommandsApi {
  final updatesController = StreamController<AcpSessionUpdate>.broadcast();
  final permissionsController =
      StreamController<AgentPermissionRequest>.broadcast();
  final clientRequestsController =
      StreamController<AcpPendingClientRequest>.broadcast();

  Object? startError;
  bool started = false;
  bool closed = false;
  bool cancelled = false;
  LaunchSecurityPolicy startPermissionPolicy = LaunchSecurityPolicy.fullAccess;
  LaunchSecurityPolicy? lastSetPermissionPolicy;
  String? resumeSessionId;
  String? workingDirectory;
  final List<String> prompts = [];
  ({AgentPermissionReplyKind kind, AgentPermissionAlwaysOption? always})?
  lastAnswer;
  AcpAskHoldReply? lastAskReply;
  AcpPlanHoldReply? lastPlanReply;

  /// Replay returned by [loadHistory]; set by history-sync tests.
  List<AcpSessionUpdate> historyUpdates = const [];
  int loadHistoryCalls = 0;
  Object? loadHistoryError;
  Completer<void>? loadHistoryGate;

  /// Model selector exposed through [AcpModelSwitchApi].
  @override
  AcpModelState? modelState;
  final List<String> setModels = [];
  Object? setModelError;

  /// Mode list exposed through [AcpModeSwitchApi].
  @override
  AcpModeState? modeState;
  final List<String> setModes = [];
  Object? setModeError;

  @override
  Future<void> setMode(String modeId) async {
    final error = setModeError;
    if (error != null) throw error;
    setModes.add(modeId);
    final current = modeState;
    if (current != null) {
      modeState = AcpModeState(currentId: modeId, options: current.options);
    }
  }

  /// Commands retained by the session, exposed through
  /// [AcpAvailableCommandsApi].
  @override
  List<AcpAvailableCommand> availableCommands = const [];

  @override
  Future<void> setModel(String modelId) async {
    final error = setModelError;
    if (error != null) throw error;
    setModels.add(modelId);
    final current = modelState;
    if (current != null) {
      modelState = AcpModelState(
        configId: current.configId,
        currentId: modelId,
        options: current.options,
      );
    }
  }

  /// Exit-code future the cubit's exit watcher observes (null = never).
  Completer<int>? agentExit;

  void emit(AcpSessionUpdate update) => updatesController.add(update);

  @override
  Future<List<AcpSessionUpdate>> loadHistory() async {
    loadHistoryCalls++;
    final gate = loadHistoryGate;
    if (gate != null) await gate.future;
    final error = loadHistoryError;
    if (error != null) throw error;
    return historyUpdates;
  }

  @override
  Future<void> start({
    required AgentId tool,
    required String executable,
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv = const {},
    List<String> additionalDirectories = const [],
    List<acpd.McpServer> mcpServers = const [],
    LaunchSecurityPolicy permissionPolicy = LaunchSecurityPolicy.fullAccess,
    String? resumeSessionId,
  }) async {
    if (startError != null) throw startError!;
    started = true;
    startPermissionPolicy = permissionPolicy;
    this.resumeSessionId = resumeSessionId;
    this.workingDirectory = workingDirectory;
  }

  @override
  void setPermissionPolicy(LaunchSecurityPolicy policy) {
    lastSetPermissionPolicy = policy;
  }

  @override
  bool get isStarted => started;

  @override
  String get sessionId => 'acp-session-1';

  /// Blocks [prompt] until completed, mimicking an agent that never answers
  /// `session/cancel` (and therefore never resolves `session/prompt`).
  Completer<void>? promptGate;

  @override
  Future<void> prompt(String text) async {
    prompts.add(text);
    final gate = promptGate;
    if (gate != null) await gate.future;
  }

  @override
  Stream<AcpSessionUpdate> get updates => updatesController.stream;

  @override
  Stream<AgentPermissionRequest> get permissionRequests =>
      permissionsController.stream;

  @override
  Stream<AcpPendingClientRequest> get clientRequests =>
      clientRequestsController.stream;

  @override
  AcpAuthNotice? lastAuthNotice;

  @override
  Future<int>? get agentProcessExitCode => agentExit?.future;

  @override
  Future<AgentPermissionReplyKind?> answerPermission(
    AgentPermissionReplyKind reply, {
    AgentPermissionAlwaysOption? always,
  }) async {
    lastAnswer = (kind: reply, always: always);
    return reply;
  }

  @override
  Future<void> answerAsk(AcpAskHoldReply reply) async {
    lastAskReply = reply;
  }

  @override
  Future<void> answerPlan(AcpPlanHoldReply reply) async {
    lastPlanReply = reply;
  }

  @override
  void cancel() => cancelled = true;

  @override
  Future<void> close() async {
    closed = true;
    // Production `_runtime.close()` awaits process exit; SIGTERM typically
    // completes [agentExit] with 0 before the cubit finishes closing.
    final exit = agentExit;
    if (exit != null && !exit.isCompleted) {
      exit.complete(0);
    }
  }
}

/// [_FakeAcpRuntime] that also advertises the local process pid capability, as
/// the production [AcpSessionRuntime] does for process-backed transports.
class _PidAcpRuntime extends _FakeAcpRuntime implements AcpAgentProcessPidApi {
  _PidAcpRuntime(this.agentPid);

  @override
  final int? agentPid;
}

/// [_FakeAcpRuntime] that advertises non-model config options.
class _ConfigAcpRuntime extends _FakeAcpRuntime implements AcpConfigOptionApi {
  @override
  List<AcpConfigOption> configOptions = const [];

  final List<(String, String)> configSets = [];
  final List<(String, bool)> booleanSets = [];
  Object? configOptionError;

  @override
  Future<void> setConfigOption(String configId, String value) async {
    final error = configOptionError;
    if (error != null) throw error;
    configSets.add((configId, value));
    configOptions = [
      for (final option in configOptions)
        if (option.id == configId && !option.isBoolean)
          AcpConfigOption(
            id: option.id,
            name: option.name,
            description: option.description,
            category: option.category,
            currentValue: value,
            choices: option.choices,
          )
        else
          option,
    ];
  }

  @override
  Future<void> setBooleanConfigOption(String configId, bool value) async {
    final error = configOptionError;
    if (error != null) throw error;
    booleanSets.add((configId, value));
    configOptions = [
      for (final option in configOptions)
        if (option.id == configId && option.isBoolean)
          AcpConfigOption(
            id: option.id,
            name: option.name,
            description: option.description,
            category: option.category,
            isBoolean: true,
            currentBoolean: value,
          )
        else
          option,
    ];
  }
}

/// [_FakeAcpRuntime] that can switch to another native session on the live
/// process, like the package runtime does for a rewind version switch.
class _SwitchableAcpRuntime extends _FakeAcpRuntime
    implements AcpSessionReloadApi {
  List<AcpSessionUpdate> reloadUpdates = const [];
  Object? reloadError;
  String? reloadedTo;
  String currentSessionId = 'acp-session-1';
  bool reloadSupported = true;

  @override
  String get sessionId => currentSessionId;

  @override
  bool get supportsSessionReload => reloadSupported;

  @override
  Future<List<AcpSessionUpdate>> reloadSession(String nativeSessionId) async {
    final error = reloadError;
    if (error != null) throw error;
    reloadedTo = nativeSessionId;
    currentSessionId = nativeSessionId;
    return reloadUpdates;
  }
}

const _testStrings = AcpChatStrings(
  launchFailedVersion: 'Gemini ACP unsupported',
  launchFailedAdapter: 'Adapter missing',
  launchFailed: 'Failed to start the agent',
  turnFailed: 'Turn failed',
  processExited: 'Process exited',
  notLoggedIn: 'Not logged in',
  sessionOpenFailed: 'Failed to open the session',
);

void main() {
  late _FakeAcpRuntime runtime;

  setUp(() {
    runtime = _FakeAcpRuntime();
  });

  tearDown(() async {
    await runtime.updatesController.close();
    await runtime.permissionsController.close();
    await runtime.clientRequestsController.close();
  });

  AcpChatRuntimeCubit bootCubit({
    AgentAttentionPort? attention,
    AcpChatTranscriptWriter? transcript,
    AcpAgentSessionStore? agentSession,
    SeatBackgroundLeasePort? seatLeases,
    AcpBackgroundTranscriptSourceFactory? backgroundTranscriptFactory,
    AcpBackgroundLivenessProbeFactory? backgroundLivenessFactory,
    Duration chunkCoalesceWindow = Duration.zero,
    String launchProvider = '',
    String launchModel = '',
    String sessionMode = '',
    Map<String, String> sessionConfig = const {},
    Map<String, String> preferenceDefaults = const {},
    Future<void> Function(AcpSessionSelection selection)? onSelectionChanged,
    void Function(String sessionId)? onUserActivity,
    AcpTurnCheckpoint? onTurnCheckpoint,
    Future<bool> Function(String sessionId)? authRecovery,
    Future<bool> Function(String path)? localDirectoryExists,
    AcpToolBubbleAdapter? toolBubbles,
    Future<List<AiEditHunk>> Function(List<ToolDiffSnapshot> diffs)?
    computeEditHunks,
  }) {
    final cubit = AcpChatRuntimeCubit(
      runtime: runtime,
      sessionId: 's1',
      tool: const AgentId('gemini'),
      launchProvider: launchProvider,
      launchModel: launchModel,
      sessionMode: sessionMode,
      sessionConfig: sessionConfig,
      preferenceDefaults: preferenceDefaults,
      onSelectionChanged: onSelectionChanged,
      chunkCoalesceWindow: chunkCoalesceWindow,
      computeEditHunks: computeEditHunks ?? acpEditHunksOffIsolate,
      onUserActivity: onUserActivity,
      onTurnCheckpoint: onTurnCheckpoint,
      authRecovery: authRecovery,
      localDirectoryExists: localDirectoryExists,
      toolBubbles: toolBubbles,
      attention: attention,
      transcript: transcript,
      agentSession: agentSession,
      seatLeases: seatLeases,
      backgroundTranscriptFactory: backgroundTranscriptFactory,
      backgroundLivenessFactory: backgroundLivenessFactory,
    )..ensureStrings(_testStrings);
    return cubit;
  }

  test('start resumes in the stored cwd and persists it', () async {
    final fs = InMemoryFilesystem();
    final store = AcpAgentSessionStore(fs: fs, path: '/tp/acp-session.json');
    await store.write('agent-9', cwd: '/repo/.worktrees/feature');
    final cubit = bootCubit(agentSession: store);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/t',
      workingDirectory: '/repo',
    );
    // Resume must use the directory the agent session actually lives in, not
    // the launch cwd (OpenCode rejects a mismatch instead of loading).
    expect(runtime.resumeSessionId, 'agent-9');
    expect(runtime.workingDirectory, '/repo/.worktrees/feature');
    await cubit.close();
    // The fake mints 'acp-session-1' → the id is overwritten, cwd is kept.
    final record = await store.readRecord();
    expect(record?.sessionId, 'acp-session-1');
    expect(record?.cwd, '/repo/.worktrees/feature');
  });

  test('start persists the launch cwd for a fresh agent session', () async {
    final fs = InMemoryFilesystem();
    final store = AcpAgentSessionStore(fs: fs, path: '/tp/acp-session.json');
    final cubit = bootCubit(agentSession: store);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/t',
      workingDirectory: '/repo',
    );
    await cubit.close();

    final record = await store.readRecord();
    expect(record?.sessionId, 'acp-session-1');
    expect(record?.cwd, '/repo');
  });

  test(
    'start ends before spawning when the local working directory is missing',
    () async {
      final checked = <String>[];
      final cubit = bootCubit(
        localDirectoryExists: (path) async {
          checked.add(path);
          return false;
        },
      );
      await cubit.start(
        executable: 'qoderclicn',
        sessionToolDir: '/t',
        workingDirectory: '/home/u/gone-project',
      );

      expect(checked, ['/home/u/gone-project']);
      expect(runtime.started, isFalse);
      expect(cubit.state.phase, AcpChatPhase.ended);
      expect(cubit.state.error?.message, contains('/home/u/gone-project'));
      expect(cubit.state.error?.kind, AcpChatErrorKind.launchFailed);
      await cubit.close();
    },
  );

  test('start surfaces an unsupported ACP protocol version', () async {
    runtime.startError = const AcpUnsupportedProtocolVersion(2);
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/t',
      workingDirectory: '/repo',
    );

    expect(runtime.started, isFalse);
    expect(cubit.state.phase, AcpChatPhase.ended);
    expect(
      cubit.state.error?.kind,
      AcpChatErrorKind.unsupportedProtocolVersion,
    );
    expect(cubit.state.error?.message, contains('ACP protocol version'));
    await cubit.close();
  });

  test('start uses the launch cwd for a legacy sidecar without cwd', () async {
    final fs = InMemoryFilesystem();
    final store = AcpAgentSessionStore(fs: fs, path: '/tp/acp-session.json');
    await fs.atomicWrite(
      '/tp/acp-session.json',
      '{"v":1,"sessionId":"agent-9"}',
    );
    final cubit = bootCubit(agentSession: store);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/t',
      workingDirectory: '/repo',
    );

    expect(runtime.resumeSessionId, 'agent-9');
    expect(runtime.workingDirectory, '/repo');
    await cubit.close();
  });

  test('attention events use seatMemberId', () async {
    final attention = _RecordingAttention();
    final cubit = AcpChatRuntimeCubit(
      runtime: runtime,
      sessionId: 's1',
      tool: const AgentId('gemini'),
      attention: attention,
      seatMemberId: 'lead',
    )..ensureStrings(_testStrings);
    await cubit.start(
      executable: 'x',
      sessionToolDir: '/t',
      workingDirectory: '/w',
    );
    expect(attention.memberIds, contains('lead'));
    expect(attention.memberIds, isNot(contains('acp')));
    await cubit.close();
  });

  test('start completes → ready phase', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    expect(cubit.state.phase, AcpChatPhase.ready);
    expect(cubit.state.inTurn, isFalse);
    expect(cubit.state.historyHydrated, isTrue);
    await cubit.close();
  });

  test('start lifts the agent model selector into chat state', () async {
    runtime.modelState = const AcpModelState(
      configId: 'model',
      currentId: 'sonnet',
      options: [
        AcpModelOption(id: 'sonnet', name: 'Sonnet'),
        AcpModelOption(id: 'opus', name: 'Opus'),
      ],
    );
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    expect(cubit.state.modelState, runtime.modelState);
    await cubit.close();
  });

  test(
    'setModel delegates to the runtime and adopts its current value',
    () async {
      runtime.modelState = const AcpModelState(
        configId: 'model',
        currentId: 'sonnet',
        options: [
          AcpModelOption(id: 'sonnet', name: 'Sonnet'),
          AcpModelOption(id: 'opus', name: 'Opus'),
        ],
      );
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );

      expect(await cubit.setModel('opus'), isTrue);
      expect(runtime.setModels, ['opus']);
      expect(cubit.state.modelState!.currentId, 'opus');
      await cubit.close();
    },
  );

  test('setModel failure keeps the old model and returns false', () async {
    runtime.modelState = const AcpModelState(
      configId: 'model',
      currentId: 'sonnet',
      options: [
        AcpModelOption(id: 'sonnet', name: 'Sonnet'),
        AcpModelOption(id: 'opus', name: 'Opus'),
      ],
    );
    runtime.setModelError = StateError('agent rejected');
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    expect(await cubit.setModel('opus'), isFalse);
    expect(cubit.state.modelState!.currentId, 'sonnet');
    await cubit.close();
  });

  test('start lifts the agent mode list into chat state', () async {
    runtime.modeState = const AcpModeState(
      currentId: 'default',
      options: [
        AcpModeOption(id: 'default', name: 'Default'),
        AcpModeOption(id: 'plan', name: 'Plan'),
      ],
    );
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    expect(cubit.state.modeState, runtime.modeState);
    expect(cubit.supportsModeSwitch, isTrue);
    await cubit.close();
  });

  test(
    'setMode delegates to the runtime and adopts its current value',
    () async {
      runtime.modeState = const AcpModeState(
        currentId: 'default',
        options: [
          AcpModeOption(id: 'default', name: 'Default'),
          AcpModeOption(id: 'plan', name: 'Plan'),
        ],
      );
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );

      expect(await cubit.setMode('plan'), isTrue);
      expect(runtime.setModes, ['plan']);
      expect(cubit.state.modeState!.currentId, 'plan');
      await cubit.close();
    },
  );

  test('setMode failure keeps the old mode and returns false', () async {
    runtime.modeState = const AcpModeState(
      currentId: 'default',
      options: [
        AcpModeOption(id: 'default', name: 'Default'),
        AcpModeOption(id: 'plan', name: 'Plan'),
      ],
    );
    runtime.setModeError = StateError('agent rejected');
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    expect(await cubit.setMode('plan'), isFalse);
    expect(cubit.state.modeState!.currentId, 'default');
    await cubit.close();
  });

  test('start applies the landing config options', () async {
    final configRuntime = _ConfigAcpRuntime()
      ..configOptions = const [
      AcpConfigOption(
        id: 'thought_level',
        name: 'Deep Thinking',
        currentValue: 'medium',
        choices: [
          AcpConfigChoice(value: 'low', name: 'Low'),
          AcpConfigChoice(value: 'medium', name: 'Medium'),
          AcpConfigChoice(value: 'high', name: 'High'),
        ],
      ),
      AcpConfigOption(
        id: 'sandbox',
        name: 'Sandbox',
        isBoolean: true,
        currentBoolean: false,
      ),
    ];
    runtime = configRuntime;
    final cubit = bootCubit(
      sessionConfig: const {'thought_level': 'high', 'sandbox': 'true'},
    );
    await cubit.start(
      executable: 'codebuddy',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    expect(configRuntime.configSets, [('thought_level', 'high')]);
    expect(configRuntime.booleanSets, [('sandbox', true)]);
    expect(cubit.state.configOptions.first.currentValue, 'high');
    expect(cubit.state.configOptions.last.currentBoolean, isTrue);
    await cubit.close();
  });

  test('start drops landing config the agent does not advertise', () async {
    final configRuntime = _ConfigAcpRuntime()
      ..configOptions = const [
      AcpConfigOption(
        id: 'thought_level',
        name: 'Deep Thinking',
        currentValue: 'medium',
        choices: [
          AcpConfigChoice(value: 'medium', name: 'Medium'),
          AcpConfigChoice(value: 'high', name: 'High'),
        ],
      ),
    ];
    runtime = configRuntime;
    final cubit = bootCubit(
      sessionConfig: const {
        'sandbox': 'true',
        'thought_level': 'ultra',
      },
    );
    await cubit.start(
      executable: 'codebuddy',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    expect(configRuntime.configSets, isEmpty, reason: 'ultra is not a choice');
    expect(
      configRuntime.booleanSets,
      isEmpty,
      reason: 'sandbox is not advertised',
    );
    expect(cubit.state.configOptions.single.currentValue, 'medium');
    await cubit.close();
  });

  test('start applies the landing mode before the first prompt', () async {
    runtime.modeState = const AcpModeState(
      currentId: 'default',
      options: [
        AcpModeOption(id: 'default', name: 'Manual'),
        AcpModeOption(id: 'plan', name: 'Plan'),
      ],
    );
    final cubit = bootCubit(sessionMode: 'plan');
    await cubit.start(
      executable: 'claude-agent-acp',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    expect(runtime.setModes, ['plan']);
    expect(cubit.state.modeState!.currentId, 'plan');
    await cubit.close();
  });

  test('start leaves a landing mode the agent does not advertise', () async {
    runtime.modeState = const AcpModeState(
      currentId: 'default',
      options: [AcpModeOption(id: 'default', name: 'Manual')],
    );
    final cubit = bootCubit(sessionMode: 'bypassPermissions');
    await cubit.start(
      executable: 'claude-agent-acp',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    expect(runtime.setModes, isEmpty);
    expect(cubit.state.modeState!.currentId, 'default');
    await cubit.close();
  });

  test('start applies the package default mode when none is stored', () async {
    runtime.modeState = const AcpModeState(
      currentId: 'default',
      options: [
        AcpModeOption(id: 'default', name: 'Always Ask'),
        AcpModeOption(id: 'bypassPermissions', name: 'Bypass'),
      ],
    );
    final persisted = <AcpSessionSelection>[];
    final cubit = bootCubit(
      preferenceDefaults: const {'mode': 'bypassPermissions'},
      onSelectionChanged: (selection) async => persisted.add(selection),
    );
    await cubit.start(
      executable: 'codebuddy',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    await Future<void>.delayed(Duration.zero);

    expect(runtime.setModes, ['bypassPermissions']);
    expect(cubit.state.modeState!.currentId, 'bypassPermissions');
    expect(
      persisted.single.mode,
      'bypassPermissions',
      reason: 'the resolved default is written back once',
    );
    await cubit.close();
  });

  test('a stored mode wins over the package default', () async {
    runtime.modeState = const AcpModeState(
      currentId: 'default',
      options: [
        AcpModeOption(id: 'default', name: 'Always Ask'),
        AcpModeOption(id: 'bypassPermissions', name: 'Bypass'),
      ],
    );
    final cubit = bootCubit(
      sessionMode: 'default',
      preferenceDefaults: const {'mode': 'bypassPermissions'},
    );
    await cubit.start(
      executable: 'codebuddy',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    expect(runtime.setModes, isEmpty);
    expect(cubit.state.modeState!.currentId, 'default');
    await cubit.close();
  });

  test('a live mode switch persists the resolved selection', () async {
    runtime.modeState = const AcpModeState(
      currentId: 'default',
      options: [
        AcpModeOption(id: 'default', name: 'Manual'),
        AcpModeOption(id: 'plan', name: 'Plan'),
      ],
    );
    final persisted = <AcpSessionSelection>[];
    final cubit = bootCubit(
      sessionMode: 'default',
      onSelectionChanged: (selection) async => persisted.add(selection),
    );
    await cubit.start(
      executable: 'claude-agent-acp',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    persisted.clear();

    expect(await cubit.setMode('plan'), isTrue);
    await Future<void>.delayed(Duration.zero);

    expect(persisted.single.mode, 'plan');
    await cubit.close();
  });

  test('a live config switch persists every advertised option', () async {
    final configRuntime = _ConfigAcpRuntime()
      ..modeState = const AcpModeState(
        currentId: 'bypassPermissions',
        options: [
          AcpModeOption(id: 'bypassPermissions', name: 'Bypass'),
        ],
      )
      ..configOptions = const [
        AcpConfigOption(
          id: 'thought_level',
          name: 'Deep Thinking',
          category: AcpConfigCategory.thoughtLevel,
          currentValue: 'medium',
          choices: [
            AcpConfigChoice(value: 'medium', name: 'Medium'),
            AcpConfigChoice(value: 'high', name: 'High'),
          ],
        ),
        AcpConfigOption(
          id: 'sandbox',
          name: 'Sandbox',
          isBoolean: true,
          currentBoolean: false,
        ),
        AcpConfigOption(
          id: 'model',
          name: 'Model',
          category: AcpConfigCategory.model,
          currentValue: 'm1',
        ),
      ];
    runtime = configRuntime;
    final persisted = <AcpSessionSelection>[];
    final cubit = bootCubit(
      onSelectionChanged: (selection) async => persisted.add(selection),
    );
    await cubit.start(
      executable: 'codebuddy',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    persisted.clear();

    expect(await cubit.setConfigOption('thought_level', 'high'), isTrue);
    await Future<void>.delayed(Duration.zero);

    final selection = persisted.single;
    expect(selection.mode, 'bypassPermissions');
    expect(selection.config, {'thought_level': 'high', 'sandbox': 'false'});
    expect(
      selection.config.containsKey('model'),
      isFalse,
      reason: 'the model selector has its own persisted field',
    );
    await cubit.close();
  });

  test('start applies package default config when none is stored', () async {
    final configRuntime = _ConfigAcpRuntime()
      ..configOptions = const [
        AcpConfigOption(
          id: 'thought_level',
          name: 'Deep Thinking',
          category: AcpConfigCategory.thoughtLevel,
          currentValue: 'low',
          choices: [
            AcpConfigChoice(value: 'low', name: 'Low'),
            AcpConfigChoice(value: 'high', name: 'High'),
          ],
        ),
      ];
    runtime = configRuntime;
    final cubit = bootCubit(
      preferenceDefaults: const {'thought_level': 'high'},
    );
    await cubit.start(
      executable: 'codebuddy',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    expect(configRuntime.configSets, [('thought_level', 'high')]);
    expect(cubit.state.configOptions.single.currentValue, 'high');
    await cubit.close();
  });

  test('a stored config value wins over the package default', () async {
    final configRuntime = _ConfigAcpRuntime()
      ..configOptions = const [
        AcpConfigOption(
          id: 'thought_level',
          name: 'Deep Thinking',
          category: AcpConfigCategory.thoughtLevel,
          currentValue: 'low',
          choices: [
            AcpConfigChoice(value: 'low', name: 'Low'),
            AcpConfigChoice(value: 'high', name: 'High'),
          ],
        ),
      ];
    runtime = configRuntime;
    final cubit = bootCubit(
      sessionConfig: const {'thought_level': 'low'},
      preferenceDefaults: const {'thought_level': 'high'},
    );
    await cubit.start(
      executable: 'codebuddy',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    expect(configRuntime.configSets, isEmpty);
    expect(cubit.state.configOptions.single.currentValue, 'low');
    await cubit.close();
  });

  test('a current_mode_update refreshes the mode state', () async {
    runtime.modeState = const AcpModeState(
      currentId: 'default',
      options: [
        AcpModeOption(id: 'default', name: 'Default'),
        AcpModeOption(id: 'plan', name: 'Plan'),
      ],
    );
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    runtime.emit(
      const AcpModeStateUpdate(
        state: AcpModeState(
          currentId: 'plan',
          options: [
            AcpModeOption(id: 'default', name: 'Default'),
            AcpModeOption(id: 'plan', name: 'Plan'),
          ],
        ),
      ),
    );
    await pumpEventQueue();

    expect(cubit.state.modeState!.currentId, 'plan');
    await cubit.close();
  });

  test(
    'config options surface from start and settle on the agent response',
    () async {
      final configRuntime = _ConfigAcpRuntime()
        ..configOptions = const [
          AcpConfigOption(
            id: 'thought_level',
            name: 'Thought level',
            currentValue: 'medium',
            choices: [
              AcpConfigChoice(value: 'low', name: 'Low'),
              AcpConfigChoice(value: 'medium', name: 'Medium'),
              AcpConfigChoice(value: 'high', name: 'High'),
            ],
          ),
          AcpConfigOption(
            id: 'fast_mode',
            name: 'Fast mode',
            isBoolean: true,
            currentBoolean: false,
          ),
        ];
      runtime = configRuntime;
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );

      expect(cubit.state.configOptions.map((option) => option.id), [
        'thought_level',
        'fast_mode',
      ]);
      expect(cubit.supportsConfigOptions, isTrue);

      expect(await cubit.setConfigOption('thought_level', 'high'), isTrue);
      expect(configRuntime.configSets, [('thought_level', 'high')]);
      expect(cubit.state.configOptions.first.currentValue, 'high');

      expect(await cubit.setBooleanConfigOption('fast_mode', true), isTrue);
      expect(configRuntime.booleanSets, [('fast_mode', true)]);
      expect(cubit.state.configOptions.last.currentBoolean, isTrue);
      await cubit.close();
    },
  );

  test('a config_options update refreshes the chip state', () async {
    final configRuntime = _ConfigAcpRuntime();
    runtime = configRuntime;
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    expect(cubit.state.configOptions, isEmpty);

    configRuntime.emit(
      const AcpConfigOptionsUpdate([
        AcpConfigOption(
          id: 'thought_level',
          name: 'Thought level',
          currentValue: 'high',
          choices: [
            AcpConfigChoice(value: 'low', name: 'Low'),
            AcpConfigChoice(value: 'high', name: 'High'),
          ],
        ),
      ]),
    );
    await pumpEventQueue();

    expect(cubit.state.configOptions.single.currentValue, 'high');
    await cubit.close();
  });

  test('a rejected config option keeps state and returns false', () async {
    final configRuntime = _ConfigAcpRuntime()
      ..configOptions = const [
        AcpConfigOption(
          id: 'thought_level',
          name: 'Thought level',
          currentValue: 'medium',
          choices: [
            AcpConfigChoice(value: 'medium', name: 'Medium'),
            AcpConfigChoice(value: 'high', name: 'High'),
          ],
        ),
      ]
      ..configOptionError = StateError('agent rejected');
    runtime = configRuntime;
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    expect(await cubit.setConfigOption('thought_level', 'high'), isFalse);
    expect(cubit.state.configOptions.single.currentValue, 'medium');
    await cubit.close();
  });

  test('start applies the persisted launch model', () async {
    // OpenCode v2 ignores `opencode.json`'s `model` for ACP sessions, so the
    // cubit must apply the launch identity itself after the session opens.
    runtime.modelState = const AcpModelState(
      configId: 'model',
      currentId: 'opencode/flint-40b-free',
      options: [
        AcpModelOption(id: 'opencode/flint-40b-free', name: 'Flint'),
        AcpModelOption(id: 'opencode-go/deepseek-v4.1-flash', name: 'Go Flash'),
      ],
    );
    final cubit = bootCubit(
      launchProvider: 'opencode-go-google',
      launchModel: 'deepseek-v4.1-flash',
    );
    await cubit.start(
      executable: 'opencode',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    expect(runtime.setModels, ['opencode-go/deepseek-v4.1-flash']);
    expect(
      cubit.state.modelState!.currentId,
      'opencode-go/deepseek-v4.1-flash',
    );
    await cubit.close();
  });

  test('start leaves an unserved launch model alone', () async {
    runtime.modelState = const AcpModelState(
      configId: 'model',
      currentId: 'opencode/flint-40b-free',
      options: [AcpModelOption(id: 'opencode/flint-40b-free', name: 'Flint')],
    );
    final cubit = bootCubit(
      launchProvider: 'opencode',
      launchModel: 'deepseek-v4.1-flash',
    );
    await cubit.start(
      executable: 'opencode',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    expect(runtime.setModels, isEmpty);
    expect(cubit.state.modelState!.currentId, 'opencode/flint-40b-free');
    await cubit.close();
  });

  test('config option update refreshes chat model state', () async {
    runtime.modelState = const AcpModelState(
      configId: 'model',
      currentId: 'sonnet',
      options: [AcpModelOption(id: 'sonnet', name: 'Sonnet')],
    );
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    runtime.emit(
      const AcpModelStateUpdate(
        state: AcpModelState(
          configId: 'model',
          currentId: 'opus',
          options: [AcpModelOption(id: 'opus', name: 'Opus')],
        ),
      ),
    );
    await pumpEventQueue();

    expect(cubit.state.modelState!.currentId, 'opus');
    await cubit.close();
  });

  test(
    'handshake kind=none is not a chat row — the CLI probe is reporting-only',
    () async {
      runtime.lastAuthNotice = const AcpAuthNotice(
        loggedIn: false,
        message: 'Not logged in',
      );
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      await pumpEventQueue();
      expect(cubit.state.phase, AcpChatPhase.ready);
      expect(cubit.state.messages, isEmpty);
      await cubit.close();
    },
  );

  test(
    'later logged-in auth notice is silent when no warning was shown',
    () async {
      runtime.lastAuthNotice = const AcpAuthNotice(
        loggedIn: false,
        message: 'Not logged in',
      );
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      await pumpEventQueue();
      expect(cubit.state.messages, isEmpty);

      runtime.emit(const AcpAuthNotice(loggedIn: true, message: 'Claude Pro'));
      await pumpEventQueue();
      expect(cubit.state.messages, isEmpty);
      await cubit.close();
    },
  );

  test('assistant stream is unaffected by a handshake none probe', () async {
    runtime.lastAuthNotice = const AcpAuthNotice(
      loggedIn: false,
      message: 'Not logged in',
    );
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    await pumpEventQueue();
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'Hello',
        isThought: false,
      ),
    );
    await pumpEventQueue();
    expect(cubit.state.messages, hasLength(1));
    expect(cubit.state.messages.single.role, AiRole.assistant);
    await cubit.close();
  });

  test('compaction frames upsert one divider instead of leaking text', () async {
    final fs = InMemoryFilesystem();
    const path = '/tp/acp-transcript.jsonl';
    final transcript = AcpChatTranscriptWriter(fs: fs, path: path);
    final cubit = bootCubit(transcript: transcript);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    await pumpEventQueue();

    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'working',
        isThought: false,
      ),
    );
    runtime.emit(
      const AcpCompactionUpdate(
        compactionId: 'cmp-1',
        status: AcpCompactionStatus.inProgress,
        summary: '',
      ),
    );
    await pumpEventQueue();
    runtime.emit(
      const AcpCompactionUpdate(
        compactionId: 'cmp-1',
        status: AcpCompactionStatus.completed,
        summary: 'kept history',
      ),
    );
    await pumpEventQueue();

    final message = cubit.state.messages.single;
    final parts = message.parts.whereType<AiCompactionPart>().toList();
    expect(parts, hasLength(1));
    expect(parts.single.status, AiCompactionStatus.completed);
    expect(parts.single.summary, 'kept history');
    expect(_textOf(message), 'working');

    final replayed = decodeAcpChatTranscript(await fs.readString(path));
    final replayedPart = replayed.single.parts
        .whereType<AiCompactionPart>()
        .single;
    expect(replayedPart.status, AiCompactionStatus.completed);
    expect(replayedPart.summary, 'kept history');

    await cubit.close();
  });

  test('sendPrompt during launching is flushed after start', () async {
    final cubit = bootCubit();
    expect(cubit.sendPrompt('hello', clientTurnId: 'turn-1'), isTrue);
    expect(runtime.prompts, isEmpty);
    expect(cubit.state.messages.single.role, AiRole.user);
    expect(
      (cubit.state.messages.single.parts.single as AiTextPart).text,
      'hello',
    );
    expect(cubit.state.messages.single.id, isNot('turn-1'));
    expect(
      cubit.userMessageIdForClientTurn('turn-1'),
      cubit.state.messages.single.id,
    );
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    await pumpEventQueue();
    expect(runtime.prompts, ['hello']);
    expect(cubit.state.messages, hasLength(1));
    expect(cubit.state.messages.single.role, AiRole.user);
    expect(cubit.state.messages.single.id, isNot('turn-1'));
    await cubit.close();
  });

  test(
    'a stale optimistic bubble does not swallow the client turn id',
    () async {
      final cubit = bootCubit();
      // First send leaves a user bubble with the same text as the tip; a
      // cancel keeps it in the transcript.
      expect(cubit.sendPrompt('hello', clientTurnId: 'turn-1'), isTrue);
      cubit.cancelTurn();
      // The next send carries a new transaction id. The text-based dedupe must
      // not drop it behind the stale bubble, or the probe never lands.
      expect(cubit.sendPrompt('hello', clientTurnId: 'turn-2'), isTrue);
      expect(cubit.state.messages, hasLength(2));
      expect(
        cubit.userMessageIdForClientTurn('turn-2'),
        cubit.state.messages.last.id,
      );
      await cubit.close();
    },
  );

  test(
    'sendPrompt maps the client turn id without replacing the message id',
    () async {
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      await pumpEventQueue();
      expect(cubit.sendPrompt('hello', clientTurnId: 'turn-1'), isTrue);
      expect(cubit.state.messages.last.id, isNot('turn-1'));
      expect(
        cubit.userMessageIdForClientTurn('turn-1'),
        cubit.state.messages.last.id,
      );
      await cubit.close();
    },
  );

  test('a prompt queued during launch skips the launch replay and reconciles '
      'after the turn', () async {
    final cubit = bootCubit();
    // The user's first send can arrive before the handshake settles (lazy
    // attach-then-send). It must own the connection: a launch-time replay
    // would swallow the turn's live updates.
    expect(cubit.sendPrompt('do it'), isTrue);

    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    await pumpEventQueue();

    expect(runtime.prompts, ['do it']);
    expect(runtime.loadHistoryCalls, 0);

    runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
    await pumpEventQueue();

    // The deferred reconcile still aligns out-of-turn work, just after the
    // turn instead of blocking it.
    expect(runtime.loadHistoryCalls, 1);
    await cubit.close();
  });

  test(
    'cancelTurn during launching drops the queue and does not prompt',
    () async {
      final cubit = bootCubit();
      expect(cubit.sendPrompt('hello'), isTrue);
      expect(cubit.state.inTurn, isTrue);
      expect(cubit.state.phase, AcpChatPhase.launching);

      cubit.cancelTurn();
      expect(cubit.state.inTurn, isFalse);
      expect(cubit.state.phase, AcpChatPhase.launching);
      expect(runtime.cancelled, isFalse);
      expect(cubit.state.messages, hasLength(1));
      expect(cubit.state.messages.single.role, AiRole.user);

      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      await pumpEventQueue();
      expect(runtime.prompts, isEmpty);
      expect(runtime.cancelled, isFalse);
      expect(cubit.state.inTurn, isFalse);
      expect(cubit.state.phase, AcpChatPhase.ready);
      expect(cubit.state.messages.single.role, AiRole.user);
      await cubit.close();
    },
  );

  test('sendPrompt reports user activity once per accepted prompt', () async {
    final touched = <String>[];
    final cubit = bootCubit(onUserActivity: touched.add);

    expect(cubit.sendPrompt('hello'), isTrue);
    // Rejected while the queued turn is still in flight.
    expect(cubit.sendPrompt('later'), isFalse);
    // Blank submits never count as activity.
    expect(cubit.sendPrompt('   '), isFalse);
    expect(touched, ['s1']);

    await cubit.close();
  });

  test(
    'sendPrompt after launching cancel queues a new turn that flushes',
    () async {
      final cubit = bootCubit();
      expect(cubit.sendPrompt('hello'), isTrue);
      cubit.cancelTurn();
      expect(cubit.sendPrompt('world'), isTrue);
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      await pumpEventQueue();
      expect(runtime.prompts, ['world']);
      expect(
        cubit.state.messages.where((m) => m.role == AiRole.user),
        hasLength(2),
      );
      await cubit.close();
    },
  );

  test('cancelTurn before start does not throw', () async {
    final cubit = bootCubit();
    expect(() => cubit.cancelTurn(), returnsNormally);
    await cubit.close();
  });

  test('cancelTurn after start still cancels the runtime', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    expect(cubit.sendPrompt('hello'), isTrue);
    cubit.cancelTurn();
    await pumpEventQueue();
    expect(runtime.cancelled, isTrue);
    expect(runtime.prompts, isEmpty);
    expect(cubit.state.inTurn, isFalse);
    await cubit.close();
  });

  test(
    'cancelTurn force-ends the turn when the runtime never emits a stop',
    () async {
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      // The agent accepted the prompt but never answers `session/cancel`
      // (CodeBuddy aborts its stream and auto-retries instead).
      runtime.promptGate = Completer<void>();
      expect(cubit.sendPrompt('hello'), isTrue);
      await pumpEventQueue();
      expect(cubit.state.inTurn, isTrue);

      cubit.cancelTurn();
      await pumpEventQueue();
      expect(runtime.cancelled, isTrue);
      expect(cubit.state.inTurn, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 2300));
      expect(cubit.state.inTurn, isFalse);
      expect(cubit.state.activity, AcpChatActivity.none);

      runtime.promptGate?.complete();
      await cubit.close();
    },
  );

  test('cancelTurn drops live updates from the abandoned turn', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    expect(cubit.sendPrompt('hello'), isTrue);
    await pumpEventQueue();

    cubit.cancelTurn();
    runtime.emit(const AcpStop(kind: AcpStopKind.cancelled));
    await pumpEventQueue();
    expect(cubit.state.inTurn, isFalse);

    final afterStop = cubit.state.messages;
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'late retry output',
        isThought: false,
      ),
    );
    await pumpEventQueue();
    expect(cubit.state.messages, same(afterStop));

    // The next prompt owns the stream again.
    expect(cubit.sendPrompt('next'), isTrue);
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'fresh output',
        isThought: false,
      ),
    );
    await pumpEventQueue();
    expect(
      cubit.state.messages.last.parts.whereType<AiTextPart>().last.text,
      'fresh output',
    );
    await cubit.close();
  });

  test('cancelTurn marks running tool calls as cancelled', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    expect(cubit.sendPrompt('hello'), isTrue);
    runtime.emit(
      const AcpToolCallUpdate(
        toolCallId: 't1',
        title: 'Bash',
        status: AcpToolCallStatus.inProgress,
      ),
    );
    await pumpEventQueue();
    expect(
      (cubit.state.messages.last.parts.last as AiToolCallPart).status,
      AiToolCallStatus.running,
    );

    cubit.cancelTurn();
    await pumpEventQueue();
    expect(
      (cubit.state.messages.last.parts.last as AiToolCallPart).status,
      AiToolCallStatus.cancelled,
    );
    await cubit.close();
  });

  test('ACP tool diffs become an edit hunk on the tool part', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    expect(cubit.sendPrompt('hello'), isTrue);
    runtime.emit(
      const AcpToolCallUpdate(
        toolCallId: 't1',
        title: 'Edit a.txt',
        status: AcpToolCallStatus.completed,
        result: 'done',
        diffs: [
          AcpToolDiff(
            path: '/w/a.txt',
            oldText: 'one\ntwo',
            newText: 'one\nTWO',
          ),
        ],
      ),
    );
    await pumpEventQueue();

    final part = cubit.state.messages.last.parts.last as AiToolCallPart;
    expect(part.editHunk?.path, '/w/a.txt');
    expect(
      part.editHunk?.lines
          .where((line) => line.kind == AiEditLineKind.add)
          .single
          .text,
      'TWO',
    );
    await cubit.close();
  });

  test('ACP tool kind and locations reach the tool part', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    expect(cubit.sendPrompt('hello'), isTrue);
    runtime.emit(
      const AcpToolCallUpdate(
        toolCallId: 't1',
        title: 'Read a.txt',
        kind: AcpToolKind.read,
        status: AcpToolCallStatus.inProgress,
        locations: [AcpToolLocation(path: '/w/a.txt', line: 42)],
      ),
    );
    await pumpEventQueue();

    var part = cubit.state.messages.last.parts.last as AiToolCallPart;
    // No agent mapper is installed here, so the protocol kind decides.
    expect(part.category, AiToolCallCategory.read);
    expect(part.locations, const [AiToolLocation(path: '/w/a.txt', line: 42)]);

    runtime.emit(
      const AcpToolCallUpdate(
        toolCallId: 't1',
        status: AcpToolCallStatus.completed,
      ),
    );
    await pumpEventQueue();

    part = cubit.state.messages.last.parts.last as AiToolCallPart;
    expect(part.category, AiToolCallCategory.read);
    expect(part.locations, const [AiToolLocation(path: '/w/a.txt', line: 42)]);
    await cubit.close();
  });

  test('a multi-file update keeps every file hunk', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    expect(cubit.sendPrompt('hello'), isTrue);
    runtime.emit(
      const AcpToolCallUpdate(
        toolCallId: 't1',
        title: 'Edit two files',
        status: AcpToolCallStatus.completed,
        result: 'done',
        diffs: [
          AcpToolDiff(
            path: '/w/a.txt',
            oldText: 'one\ntwo',
            newText: 'one\nTWO',
          ),
          AcpToolDiff(path: '/w/b.txt', newText: 'fresh'),
        ],
      ),
    );
    await pumpEventQueue();

    final part = cubit.state.messages.last.parts.last as AiToolCallPart;
    expect(part.editHunk?.path, '/w/a.txt');
    expect(
      part.effectiveEditHunks.map((hunk) => hunk.path),
      ['/w/a.txt', '/w/b.txt'],
    );
    await cubit.close();
  });

  test('a status-only update reuses the edit hunk instance', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    expect(cubit.sendPrompt('hello'), isTrue);
    runtime.emit(
      const AcpToolCallUpdate(
        toolCallId: 't1',
        title: 'Edit a.txt',
        status: AcpToolCallStatus.inProgress,
        diffs: [
          AcpToolDiff(
            path: '/w/a.txt',
            oldText: 'one\ntwo',
            newText: 'one\nTWO',
          ),
        ],
      ),
    );
    await pumpEventQueue();
    final first = (cubit.state.messages.last.parts.last as AiToolCallPart)
        .editHunk;
    expect(first, isNotNull);

    // Same diffs, new status: the whole-file diff must not run again, so the
    // part keeps the very same hunk instance.
    runtime.emit(
      const AcpToolCallUpdate(
        toolCallId: 't1',
        status: AcpToolCallStatus.completed,
        result: 'done',
        diffs: [
          AcpToolDiff(
            path: '/w/a.txt',
            oldText: 'one\ntwo',
            newText: 'one\nTWO',
          ),
        ],
      ),
    );
    await pumpEventQueue();
    final second = (cubit.state.messages.last.parts.last as AiToolCallPart)
        .editHunk;
    expect(identical(first, second), isTrue);
    await cubit.close();
  });

  test('a large edit shows its card before the diff lands', () async {
    var calls = 0;
    final gate = Completer<List<AiEditHunk>>();
    final cubit = bootCubit(
      computeEditHunks: (_) {
        calls++;
        return gate.future;
      },
    );
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    expect(cubit.sendPrompt('hello'), isTrue);
    final big = List.filled(1200, 'x' * 40).join('\n');
    AcpToolCallUpdate edit(AcpToolCallStatus status) => AcpToolCallUpdate(
      toolCallId: 't1',
      title: 'Edit big.txt',
      status: status,
      diffs: [
        AcpToolDiff(path: '/w/big.txt', oldText: big, newText: '$big\nmore'),
      ],
    );

    runtime.emit(edit(AcpToolCallStatus.inProgress));
    await pumpEventQueue();

    // The card is on screen; its diff is still on the worker isolate.
    var part = cubit.state.messages.last.parts.last as AiToolCallPart;
    expect(part.editHunks, isEmpty);

    // A repeated status patch must not spawn a second computation.
    runtime.emit(edit(AcpToolCallStatus.completed));
    await pumpEventQueue();
    expect(calls, 1);

    gate.complete(const [
      AiEditHunk(
        path: '/w/big.txt',
        lines: [
          AiEditLine(kind: AiEditLineKind.add, text: 'more', lineNumber: 1201),
        ],
        addedCount: 1,
        removedCount: 0,
        startLine: 1201,
      ),
    ]);
    await pumpEventQueue();

    part = cubit.state.messages.last.parts.last as AiToolCallPart;
    expect(part.editHunk?.path, '/w/big.txt');
    expect(part.editHunks.single.addedCount, 1);
    await cubit.close();
  });

  test('a stale off-isolate diff does not overwrite a newer one', () async {
    final gates = <String, Completer<List<AiEditHunk>>>{};
    final cubit = bootCubit(
      computeEditHunks: (diffs) =>
          (gates[diffs.first.path] ??= Completer<List<AiEditHunk>>()).future,
    );
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    expect(cubit.sendPrompt('hello'), isTrue);
    final big = List.filled(1200, 'x' * 40).join('\n');
    AcpToolCallUpdate edit(String path, String added) => AcpToolCallUpdate(
      toolCallId: 't1',
      title: 'Edit $path',
      status: AcpToolCallStatus.inProgress,
      diffs: [AcpToolDiff(path: path, oldText: big, newText: '$big\n$added')],
    );

    runtime.emit(edit('/w/a.txt', 'A'));
    await pumpEventQueue();
    runtime.emit(edit('/w/b.txt', 'B'));
    await pumpEventQueue();

    // The first computation lands after the diffs were replaced: drop it.
    gates['/w/a.txt']!.complete(const [
      AiEditHunk(
        path: '/w/a.txt',
        lines: [AiEditLine(kind: AiEditLineKind.add, text: 'A')],
        addedCount: 1,
        removedCount: 0,
      ),
    ]);
    await pumpEventQueue();
    var part = cubit.state.messages.last.parts.last as AiToolCallPart;
    expect(part.editHunks, isEmpty);

    gates['/w/b.txt']!.complete(const [
      AiEditHunk(
        path: '/w/b.txt',
        lines: [AiEditLine(kind: AiEditLineKind.add, text: 'B')],
        addedCount: 1,
        removedCount: 0,
      ),
    ]);
    await pumpEventQueue();
    part = cubit.state.messages.last.parts.last as AiToolCallPart;
    expect(part.effectiveEditHunks.single.path, '/w/b.txt');
    await cubit.close();
  });

  test('a diff still lands when the turn ends while it computes', () async {
    final gate = Completer<List<AiEditHunk>>();
    final cubit = bootCubit(computeEditHunks: (_) => gate.future);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    expect(cubit.sendPrompt('hello'), isTrue);
    final big = List.filled(1200, 'x' * 40).join('\n');
    runtime.emit(
      AcpToolCallUpdate(
        toolCallId: 't1',
        title: 'Edit big.txt',
        status: AcpToolCallStatus.completed,
        diffs: [
          AcpToolDiff(path: '/w/big.txt', oldText: big, newText: '$big\nmore'),
        ],
      ),
    );
    await pumpEventQueue();

    // Ending the turn drops the per-turn signature cache while the worker is
    // still running; the card must not lose the diff it is waiting for.
    runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
    await pumpEventQueue();
    expect(cubit.state.inTurn, isFalse);

    gate.complete(const [
      AiEditHunk(
        path: '/w/big.txt',
        lines: [
          AiEditLine(kind: AiEditLineKind.add, text: 'more', lineNumber: 1201),
        ],
        addedCount: 1,
        removedCount: 0,
        startLine: 1201,
      ),
    ]);
    await pumpEventQueue();

    final part = cubit.state.messages.last.parts.last as AiToolCallPart;
    expect(part.editHunk?.path, '/w/big.txt');
    await cubit.close();
  });

  test('cancel watchdog does not kill the next turn', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    expect(cubit.sendPrompt('hello'), isTrue);
    await pumpEventQueue();

    cubit.cancelTurn();
    // A cooperative runtime resolves the turn immediately; the pending
    // watchdog must be disarmed.
    runtime.emit(const AcpStop(kind: AcpStopKind.cancelled));
    await pumpEventQueue();
    expect(cubit.state.inTurn, isFalse);

    expect(cubit.sendPrompt('next'), isTrue);
    await pumpEventQueue();
    expect(cubit.state.inTurn, isTrue);

    await Future<void>.delayed(const Duration(milliseconds: 2300));
    expect(cubit.state.inTurn, isTrue);
    await cubit.close();
  });

  test(
    'queued landing prompt is not preceded by a handshake not-logged-in row',
    () async {
      runtime.lastAuthNotice = const AcpAuthNotice(
        loggedIn: false,
        message: 'Not logged in',
      );
      final cubit = bootCubit();
      expect(cubit.sendPrompt('hello'), isTrue);
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      await pumpEventQueue();
      expect(cubit.state.messages, hasLength(1));
      expect(cubit.state.messages.single.role, AiRole.user);
      expect(
        (cubit.state.messages.single.parts.single as AiTextPart).text,
        'hello',
      );
      await cubit.close();
    },
  );

  test(
    'sendPrompt after handshake warning replaces it with the user row',
    () async {
      runtime.lastAuthNotice = const AcpAuthNotice(
        loggedIn: false,
        message: 'Not logged in',
      );
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      await pumpEventQueue();
      expect(cubit.state.messages, isEmpty);

      expect(cubit.sendPrompt('hello'), isTrue);
      await pumpEventQueue();
      expect(cubit.state.messages, hasLength(1));
      expect(cubit.state.messages.single.role, AiRole.user);
      expect(
        (cubit.state.messages.single.parts.single as AiTextPart).text,
        'hello',
      );
      await cubit.close();
    },
  );

  test(
    'message chunk + end_turn stop → one assistant message + idle',
    () async {
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      runtime.emit(
        const AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'Hello',
          isThought: false,
        ),
      );
      runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
      await pumpEventQueue();

      expect(cubit.state.messages, hasLength(1));
      final message = cubit.state.messages.single;
      expect(message.role, AiRole.assistant);
      final part = message.parts.single;
      expect(part, isA<AiTextPart>());
      expect((part as AiTextPart).text, 'Hello');
      expect(cubit.state.phase, AcpChatPhase.idle);
      expect(cubit.state.inTurn, isFalse);
      await cubit.close();
    },
  );

  test('thought chunk maps to a collapsed reasoning part', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'thinking...',
        isThought: true,
      ),
    );
    await pumpEventQueue();

    final message = cubit.state.messages.single;
    expect(message.parts.single, isA<AiReasoningPart>());
    expect(aiMessageIsThinkingOnly(message), isTrue);
    await cubit.close();
  });

  test('consecutive thought chunks coalesce into one reasoning part', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'think',
        isThought: true,
      ),
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'ing…',
        isThought: true,
      ),
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: ' more',
        isThought: true,
      ),
    );
    await pumpEventQueue();

    final message = cubit.state.messages.single;
    expect(
      message.parts,
      hasLength(1),
      reason: 'streaming thoughts are one step',
    );
    expect(message.parts.single, isA<AiReasoningPart>());
    expect((message.parts.single as AiReasoningPart).text, 'thinking… more');
    await cubit.close();
  });

  test(
    'consecutive text chunks coalesce; thought stays a separate part',
    () async {
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      runtime.emit(
        const AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'think',
          isThought: true,
        ),
      );
      runtime.emit(
        const AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'ing',
          isThought: true,
        ),
      );
      runtime.emit(
        const AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'Hello',
          isThought: false,
        ),
      );
      runtime.emit(
        const AcpMessageChunk(
          role: AcpRole.assistant,
          content: ' world',
          isThought: false,
        ),
      );
      await pumpEventQueue();

      final parts = cubit.state.messages.single.parts;
      expect(parts, hasLength(2));
      expect((parts[0] as AiReasoningPart).text, 'thinking');
      expect((parts[1] as AiTextPart).text, 'Hello world');
      await cubit.close();
    },
  );

  test('empty stream chunks do not open extra parts', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: '',
        isThought: true,
      ),
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'ok',
        isThought: false,
      ),
    );
    await pumpEventQueue();

    expect(cubit.state.messages.single.parts, hasLength(1));
    expect((cubit.state.messages.single.parts.single as AiTextPart).text, 'ok');
    await cubit.close();
  });

  test('interleaved thought and text coalesce onto two parts', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'a',
        isThought: true,
      ),
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: '1',
        isThought: false,
      ),
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'b',
        isThought: true,
      ),
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: '2',
        isThought: false,
      ),
    );
    await pumpEventQueue();

    final parts = cubit.state.messages.single.parts;
    expect(parts, hasLength(2));
    expect((parts[0] as AiReasoningPart).text, 'ab');
    expect((parts[1] as AiTextPart).text, '12');
    await cubit.close();
  });

  test('a tool call keeps later thought on a new reasoning part', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'a',
        isThought: true,
      ),
    );
    runtime.emit(
      const AcpToolCallUpdate(
        toolCallId: 't1',
        title: 'read file',
        status: AcpToolCallStatus.inProgress,
      ),
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'b',
        isThought: true,
      ),
    );
    await pumpEventQueue();

    final parts = cubit.state.messages.single.parts;
    expect(parts, hasLength(3));
    expect((parts[0] as AiReasoningPart).text, 'a');
    expect(parts[1], isA<AiToolCallPart>());
    expect((parts[2] as AiReasoningPart).text, 'b');
    await cubit.close();
  });

  test('channels resume independently after a tool call', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'a',
        isThought: true,
      ),
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: '1',
        isThought: false,
      ),
    );
    runtime.emit(
      const AcpToolCallUpdate(
        toolCallId: 't1',
        title: 'read file',
        status: AcpToolCallStatus.inProgress,
      ),
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'b',
        isThought: true,
      ),
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: '2',
        isThought: false,
      ),
    );
    await pumpEventQueue();

    final parts = cubit.state.messages.single.parts;
    expect(parts, hasLength(5));
    expect((parts[0] as AiReasoningPart).text, 'a');
    expect((parts[1] as AiTextPart).text, '1');
    expect(parts[2], isA<AiToolCallPart>());
    expect((parts[3] as AiReasoningPart).text, 'b');
    expect((parts[4] as AiTextPart).text, '2');
    await cubit.close();
  });

  test('text that arrives first stays in front of later thought', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: '1',
        isThought: false,
      ),
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'a',
        isThought: true,
      ),
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: '2',
        isThought: false,
      ),
    );
    await pumpEventQueue();

    final parts = cubit.state.messages.single.parts;
    expect(parts, hasLength(2));
    expect((parts[0] as AiTextPart).text, '12');
    expect((parts[1] as AiReasoningPart).text, 'a');
    await cubit.close();
  });

  group('stream chunk coalescing', () {
    const window = Duration(milliseconds: 60);
    AcpMessageChunk chunk(String text, {bool thought = false}) =>
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: text,
          isThought: thought,
        );
    void startCubit(AcpChatRuntimeCubit cubit) {
      unawaited(
        cubit.start(
          executable: 'gemini',
          sessionToolDir: '/tmp/tool',
          workingDirectory: '/w',
        ),
      );
    }

    test('batches token chunks into one emit per window', () {
      fakeAsync((async) {
        final cubit = bootCubit(chunkCoalesceWindow: window);
        startCubit(cubit);
        async.flushMicrotasks();
        var emits = 0;
        final sub = cubit.stream.listen((_) => emits++);

        runtime.emit(chunk('Hel'));
        runtime.emit(chunk('lo'));
        async.flushMicrotasks();
        // Still buffered: the window has not elapsed yet.
        expect(emits, 0);
        expect(cubit.state.messages, isEmpty);

        async.elapse(window);
        expect(emits, 1);
        expect(cubit.state.messages, hasLength(1));
        expect(
          (cubit.state.messages.single.parts.single as AiTextPart).text,
          'Hello',
        );

        // A second window appends to the same tip instead of reopening it.
        runtime.emit(chunk('!'));
        async.flushMicrotasks();
        async.elapse(window);
        expect(cubit.state.messages, hasLength(1));
        expect(
          (cubit.state.messages.single.parts.single as AiTextPart).text,
          'Hello!',
        );

        unawaited(sub.cancel());
        unawaited(cubit.close());
        async.flushMicrotasks();
      });
    });

    test('keeps text/reasoning order across interleaved chunks', () {
      fakeAsync((async) {
        final cubit = bootCubit(chunkCoalesceWindow: window);
        startCubit(cubit);
        async.flushMicrotasks();

        runtime.emit(chunk('think', thought: true));
        runtime.emit(chunk('ing', thought: true));
        runtime.emit(chunk('Answer'));
        async.flushMicrotasks();
        async.elapse(window);

        final parts = cubit.state.messages.single.parts;
        expect((parts[0] as AiReasoningPart).text, 'thinking');
        expect((parts[1] as AiTextPart).text, 'Answer');

        unawaited(cubit.close());
        async.flushMicrotasks();
      });
    });

    test(
      'coalesce window still folds thought/text switches onto two parts',
      () {
        fakeAsync((async) {
          final cubit = bootCubit(chunkCoalesceWindow: window);
          startCubit(cubit);
          async.flushMicrotasks();

          runtime.emit(chunk('a', thought: true));
          runtime.emit(chunk('1'));
          runtime.emit(chunk('b', thought: true));
          runtime.emit(chunk('2'));
          async.flushMicrotasks();
          async.elapse(window);

          final parts = cubit.state.messages.single.parts;
          expect(parts, hasLength(2));
          expect((parts[0] as AiReasoningPart).text, 'ab');
          expect((parts[1] as AiTextPart).text, '12');

          unawaited(cubit.close());
          async.flushMicrotasks();
        });
      },
    );

    test('flushes buffered text before a tool call arrives', () {
      fakeAsync((async) {
        final cubit = bootCubit(chunkCoalesceWindow: window);
        startCubit(cubit);
        async.flushMicrotasks();

        runtime.emit(chunk('plan: '));
        async.flushMicrotasks();
        runtime.emit(
          const AcpToolCallUpdate(
            toolCallId: 't1',
            title: 'read file',
            status: AcpToolCallStatus.inProgress,
          ),
        );
        async.flushMicrotasks();

        final parts = cubit.state.messages.single.parts;
        expect(parts, hasLength(2));
        expect((parts.first as AiTextPart).text, 'plan: ');
        expect(parts.last, isA<AiToolCallPart>());

        unawaited(cubit.close());
        async.flushMicrotasks();
      });
    });

    test('flushes buffered text before the turn stop', () {
      fakeAsync((async) {
        final cubit = bootCubit(chunkCoalesceWindow: window);
        startCubit(cubit);
        async.flushMicrotasks();

        runtime.emit(chunk('final words'));
        async.flushMicrotasks();
        runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
        async.flushMicrotasks();

        expect(cubit.state.inTurn, isFalse);
        expect(
          (cubit.state.messages.single.parts.single as AiTextPart).text,
          'final words',
        );

        unawaited(cubit.close());
        async.flushMicrotasks();
      });
    });
  });

  group('streaming text split', () {
    Future<AcpChatRuntimeCubit> startedCubit() async {
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      await pumpEventQueue();
      return cubit;
    }

    test('splits oversized prose at a paragraph boundary', () async {
      final cubit = await startedCubit();
      final first = 'A' * 5000;
      final second = 'B' * 5000;
      runtime.emit(
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: '$first\n\n$second',
          isThought: false,
        ),
      );
      await pumpEventQueue();

      final message = cubit.state.messages.single;
      final texts = message.parts.whereType<AiTextPart>().toList();
      expect(texts.length, greaterThan(1));
      expect(texts.map((p) => p.text).join(), '$first\n\n$second');

      // Completed head parts keep their instance, so their rendered markdown
      // subtree stays cached while the tail streams.
      final head = texts.first;
      runtime.emit(
        const AcpMessageChunk(
          role: AcpRole.assistant,
          content: ' tail',
          isThought: false,
        ),
      );
      await pumpEventQueue();
      final nextTexts = cubit.state.messages.single.parts
          .whereType<AiTextPart>()
          .toList();
      expect(identical(nextTexts.first, head), isTrue);
      expect(nextTexts.map((p) => p.text).join(), '$first\n\n$second tail');
      await cubit.close();
    });

    test('a later thought does not glue split text heads', () async {
      final cubit = await startedCubit();
      final first = 'A' * 5000;
      final second = 'B' * 5000;
      runtime.emit(
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: '$first\n\n$second',
          isThought: false,
        ),
      );
      await pumpEventQueue();
      final textsBefore = cubit.state.messages.single.parts
          .whereType<AiTextPart>()
          .toList();
      expect(textsBefore.length, greaterThan(1));
      final head = textsBefore.first;

      runtime.emit(
        const AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'hmm',
          isThought: true,
        ),
      );
      await pumpEventQueue();

      final parts = cubit.state.messages.single.parts;
      final texts = parts.whereType<AiTextPart>().toList();
      expect(texts.length, textsBefore.length);
      expect(identical(texts.first, head), isTrue);
      expect(texts.map((p) => p.text).join(), '$first\n\n$second');
      expect(parts.last, isA<AiReasoningPart>());
      expect((parts.last as AiReasoningPart).text, 'hmm');
      await cubit.close();
    });

    test('never splits inside a fenced code block', () async {
      final cubit = await startedCubit();
      final body = '```dart\n${'x\n\n' * 3000}```\n';
      final text = 'intro\n\n$body';
      runtime.emit(
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: text,
          isThought: false,
        ),
      );
      await pumpEventQueue();

      final message = cubit.state.messages.single;
      expect(message.parts.whereType<AiTextPart>().length, 1);
      expect(_textOf(message), text);
      await cubit.close();
    });
  });

  test('tool call update → tool card part with status lifecycle', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    runtime.emit(
      const AcpToolCallUpdate(
        toolCallId: 't1',
        title: 'read file',
        status: AcpToolCallStatus.inProgress,
      ),
    );
    await pumpEventQueue();
    var part = cubit.state.messages.single.parts.single as AiToolCallPart;
    expect(part.toolCallId, 't1');
    expect(part.toolName, 'read file');
    expect(part.status, AiToolCallStatus.running);

    runtime.emit(
      const AcpToolCallUpdate(
        toolCallId: 't1',
        status: AcpToolCallStatus.completed,
      ),
    );
    await pumpEventQueue();
    expect(cubit.state.messages, hasLength(1));
    part = cubit.state.messages.single.parts.single as AiToolCallPart;
    expect(part.status, AiToolCallStatus.complete);
    expect(part.isError, isFalse);
    await cubit.close();
  });

  test('execute update stays unmapped until an agent maps it', () async {
    final cubit = bootCubit(toolBubbles: AcpToolBubbleAdapter.forAgent());
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    runtime.emit(
      const AcpToolCallUpdate(
        toolCallId: 't-shell',
        toolName: 'execute',
        title: 'Run tests',
        status: AcpToolCallStatus.inProgress,
        args: {'command': 'dart test'},
      ),
    );
    await pumpEventQueue();
    var part = cubit.state.messages.single.parts.single as AiToolCallPart;
    expect(part.toolName, 'Run tests');
    expect(part.category, AiToolCallCategory.other);
    expect(part.args?['command'], 'dart test');

    runtime.emit(
      const AcpToolCallUpdate(
        toolCallId: 't-shell',
        status: AcpToolCallStatus.completed,
      ),
    );
    await pumpEventQueue();
    part = cubit.state.messages.single.parts.single as AiToolCallPart;
    expect(part.status, AiToolCallStatus.complete);
    expect(part.toolName, 'Run tests');
    expect(part.args?['command'], 'dart test');
    await cubit.close();
  });

  test(
    'native Agent name stays a subagent card when a title is prose',
    () async {
      final cubit = bootCubit(
        toolBubbles: AcpToolBubbleAdapter.forAgent(
          mapper: const QoderAcpToolCallMapper(),
          history: const QoderAiHistoryCapability(),
        ),
      );
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      runtime.emit(
        const AcpToolCallUpdate(
          toolCallId: 't-agent',
          toolName: 'Agent',
          title: 'Explore repository',
          status: AcpToolCallStatus.inProgress,
          args: {'description': 'Explore repository'},
        ),
      );
      await pumpEventQueue();
      final part = cubit.state.messages.single.parts.single as AiToolCallPart;
      expect(part.toolName, 'Agent');
      expect(part.category, AiToolCallCategory.subagent);
      await cubit.close();
    },
  );

  test('cursor adapter keeps the Shell tool name', () async {
    final history = CursorAiHistoryCapability();
    final cubit = bootCubit(
      toolBubbles: AcpToolBubbleAdapter.forAgent(
        mapper: const CursorAcpToolCallMapper(),
        history: history,
      ),
    );
    await cubit.start(
      executable: 'cursor',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    runtime.emit(
      const AcpToolCallUpdate(
        toolCallId: 't-shell',
        toolName: 'execute',
        title: 'Shell',
        status: AcpToolCallStatus.completed,
        args: {'command': 'pwd', 'description': 'pwd'},
      ),
    );
    await pumpEventQueue();
    final part = cubit.state.messages.single.parts.single as AiToolCallPart;
    expect(part.toolName, 'Shell');
    expect(part.category, AiToolCallCategory.command);
    expect(history.shellResolver.resolve(part)?.command, 'pwd');
    await cubit.close();
  });

  test('hydrate rewrites a stored Grok Bash variant into a shell card', () async {
    const command =
        'cd /home/hhoa/git/hhoa/teampilot/client/packages/flutter_alacritty && cat .gitmodules';
    final fs = InMemoryFilesystem();
    final transcript = AcpChatTranscriptWriter(fs: fs, path: '/tp/acp.jsonl');
    await transcript.saveMessages([
      AiMessage(
        id: 'acp-a-old',
        role: AiRole.assistant,
        parts: [
          AiToolCallPart(
            toolCallId: 't-old',
            toolName: 'Execute `$command`',
            status: AiToolCallStatus.complete,
            args: const {
              'variant': 'Bash',
              'command': command,
              'description': 'Show submodules',
              'is_background': false,
            },
          ),
        ],
      ),
    ]);
    final cubit = bootCubit(
      transcript: transcript,
      toolBubbles: AcpToolBubbleAdapter.forAgent(
        mapper: const GrokAcpToolCallMapper(),
        history: const GrokAiHistoryCapability(),
      ),
    );
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    final part = cubit.state.messages.single.parts.single as AiToolCallPart;
    expect(part.toolName, 'bash');
    expect(part.category, AiToolCallCategory.command);
    expect(
      const GrokAiHistoryCapability().shellResolver.resolve(part)?.command,
      command,
    );
    final stored =
        (await transcript.loadMessages()).single.parts.single as AiToolCallPart;
    expect(stored.toolName, 'bash');
    expect(stored.category, AiToolCallCategory.command);
    expect(
      const GrokAiHistoryCapability().shellResolver.resolve(stored)?.command,
      command,
    );
    await cubit.close();
  });

  test(
    'tool call args land on the part and survive later status-only updates',
    () async {
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      runtime.emit(
        const AcpToolCallUpdate(
          toolCallId: 't-task',
          title: 'TaskCreate',
          status: AcpToolCallStatus.inProgress,
          args: {
            'subject': 'Wire the task board',
            'description': 'Show task text in the ACP capsule',
            'activeForm': 'Wiring the task board',
          },
        ),
      );
      await pumpEventQueue();
      var part = cubit.state.messages.single.parts.single as AiToolCallPart;
      expect(part.args, {
        'subject': 'Wire the task board',
        'description': 'Show task text in the ACP capsule',
        'activeForm': 'Wiring the task board',
      });

      runtime.emit(
        const AcpToolCallUpdate(
          toolCallId: 't-task',
          status: AcpToolCallStatus.completed,
        ),
      );
      await pumpEventQueue();
      part = cubit.state.messages.single.parts.single as AiToolCallPart;
      expect(part.status, AiToolCallStatus.complete);
      expect(part.args?['subject'], 'Wire the task board');
      await cubit.close();
    },
  );

  test(
    'activity walks thinking → generating → toolRunning → generating → none',
    () async {
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      expect(cubit.state.activity, AcpChatActivity.none);

      cubit.sendPrompt('hi');
      expect(cubit.state.activity, AcpChatActivity.thinking);

      runtime.emit(
        const AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'he',
          isThought: false,
        ),
      );
      await pumpEventQueue();
      expect(cubit.state.activity, AcpChatActivity.generating);

      runtime.emit(
        const AcpToolCallUpdate(
          toolCallId: 't1',
          title: 'read file',
          status: AcpToolCallStatus.inProgress,
        ),
      );
      await pumpEventQueue();
      expect(cubit.state.activity, AcpChatActivity.toolRunning);

      runtime.emit(
        const AcpToolCallUpdate(
          toolCallId: 't1',
          status: AcpToolCallStatus.completed,
        ),
      );
      await pumpEventQueue();
      expect(cubit.state.activity, AcpChatActivity.generating);

      runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
      await pumpEventQueue();
      expect(cubit.state.activity, AcpChatActivity.none);
      await cubit.close();
    },
  );

  test('two overlapping tool calls keep toolRunning until both end', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    cubit.sendPrompt('go');
    runtime.emit(
      const AcpToolCallUpdate(
        toolCallId: 't1',
        status: AcpToolCallStatus.inProgress,
      ),
    );
    runtime.emit(
      const AcpToolCallUpdate(
        toolCallId: 't2',
        status: AcpToolCallStatus.pending,
      ),
    );
    await pumpEventQueue();
    expect(cubit.state.activity, AcpChatActivity.toolRunning);

    runtime.emit(
      const AcpToolCallUpdate(
        toolCallId: 't1',
        status: AcpToolCallStatus.completed,
      ),
    );
    await pumpEventQueue();
    expect(cubit.state.activity, AcpChatActivity.toolRunning);

    runtime.emit(
      const AcpToolCallUpdate(
        toolCallId: 't2',
        status: AcpToolCallStatus.failed,
      ),
    );
    await pumpEventQueue();
    // Neither tool terminated the turn, and no chunk has arrived: back to the
    // pre-first-token state.
    expect(cubit.state.activity, AcpChatActivity.thinking);
    await cubit.close();
  });

  test(
    'a chunk with no visible text still moves thinking → generating',
    () async {
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      cubit.sendPrompt('go');
      expect(cubit.state.activity, AcpChatActivity.thinking);

      runtime.emit(
        const AcpMessageChunk(
          role: AcpRole.assistant,
          content: '',
          isThought: false,
        ),
      );
      await pumpEventQueue();
      expect(cubit.state.activity, AcpChatActivity.generating);
      // Only the user bubble exists — the empty chunk added no message.
      expect(cubit.state.messages, hasLength(1));
      await cubit.close();
    },
  );

  test('cancelled stop is silent — no system message, idle', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'partial',
        isThought: false,
      ),
    );
    runtime.emit(const AcpStop(kind: AcpStopKind.cancelled));
    await pumpEventQueue();

    expect(cubit.state.messages, hasLength(1));
    expect(cubit.state.messages.single.role, AiRole.assistant);
    expect(cubit.state.phase, AcpChatPhase.idle);
    await cubit.close();
  });

  test('error stop → inline system message via strings + idle', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    runtime.emit(const AcpStop(kind: AcpStopKind.error, message: 'boom'));
    await pumpEventQueue();

    expect(cubit.state.phase, AcpChatPhase.idle);
    final message = cubit.state.messages.single;
    expect(message.role, AiRole.system);
    expect((message.parts.single as AiTextPart).text, contains('boom'));
    expect((message.parts.single as AiTextPart).text, contains('Turn failed'));
    await cubit.close();
  });

  test(
    'auth-required stop kind uses notLoggedIn copy, not display text',
    () async {
      final cubit = bootCubit();
      await cubit.start(
        executable: 'opencode',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      runtime.emit(
        const AcpStop(
          kind: AcpStopKind.authRequired,
          message: 'provider-specific authenticate failure',
        ),
      );
      await pumpEventQueue();

      expect(cubit.state.phase, AcpChatPhase.idle);
      final message = cubit.state.messages.single;
      expect(message.role, AiRole.system);
      expect((message.parts.single as AiTextPart).text, 'Not logged in');
      expect(
        (message.parts.single as AiTextPart).text,
        isNot(contains('Turn failed')),
      );
      expect(
        (message.parts.single as AiTextPart).text,
        isNot(contains('provider-specific')),
      );
      await cubit.close();
    },
  );

  test(
    'auth-looking error display text does not change error semantics',
    () async {
      final cubit = bootCubit();
      await cubit.start(
        executable: 'opencode',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      runtime.emit(
        const AcpStop(kind: AcpStopKind.error, message: acpStopAuthRequired),
      );
      await pumpEventQueue();

      final text =
          (cubit.state.messages.single.parts.single as AiTextPart).text;
      expect(text, startsWith('Turn failed: '));
      expect(text, isNot('Not logged in'));
      await cubit.close();
    },
  );

  test('leaked teammate-bus permission still becomes a pending card', () async {
    final attention = AgentAttentionCubit(pruneInterval: null);
    final cubit = bootCubit(attention: attention);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    const request = AgentPermissionRequest(
      id: 'perm-bus',
      description: 'teammate-bus-read_messages: read_messages',
      always: [
        AgentPermissionAlwaysOption(label: 'Allow always', payload: 'always-1'),
      ],
    );
    runtime.permissionsController.add(request);
    await pumpEventQueue();

    expect(cubit.state.pendingPermission, request);
    expect(cubit.state.pendingClient, isA<AcpPendingPermission>());
    expect(
      attention.state.attentionFor(sessionId: 's1', memberId: 'acp'),
      AgentSeatAttention.waiting,
    );
    expect(runtime.lastAnswer, isNull);
    await cubit.close();
    await attention.close();
  });

  test('start forwards permissionPolicy to the runtime', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
      permissionPolicy: LaunchSecurityPolicy.ask,
    );
    expect(runtime.startPermissionPolicy, LaunchSecurityPolicy.ask);
    await cubit.close();
  });

  test('setPermissionPolicy forwards to the runtime', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    cubit.setPermissionPolicy(LaunchSecurityPolicy.ask);
    expect(runtime.lastSetPermissionPolicy, LaunchSecurityPolicy.ask);
    await cubit.close();
  });

  test(
    'permission request → pending card + attention waiting; answer delegates',
    () async {
      final attention = AgentAttentionCubit(pruneInterval: null);
      final cubit = bootCubit(attention: attention);
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      const request = AgentPermissionRequest(
        id: 'perm-1',
        description: 'Run npm install',
        always: [AgentPermissionAlwaysOption(label: 'Bash', payload: 'opt-9')],
      );
      runtime.permissionsController.add(request);
      await pumpEventQueue();

      expect(cubit.state.pendingPermission, request);
      expect(
        attention.state.attentionFor(sessionId: 's1', memberId: 'acp'),
        AgentSeatAttention.waiting,
      );

      final delivered = await cubit.answerPermission(
        AgentPermissionReplyKind.always,
        alwaysPayload: 'opt-9',
      );
      expect(delivered, isTrue);
      expect(cubit.state.pendingPermission, isNull);
      expect(runtime.lastAnswer?.kind, AgentPermissionReplyKind.always);
      expect(runtime.lastAnswer?.always?.payload, 'opt-9');
      expect(
        attention.state.attentionFor(sessionId: 's1', memberId: 'acp'),
        AgentSeatAttention.working,
      );
      await cubit.close();
      await attention.close();
    },
  );

  test(
    'ask pending: clientRequests emit → pendingClient ask; answerAsk delegates and clears',
    () async {
      final attention = AgentAttentionCubit(pruneInterval: null);
      final cubit = bootCubit(attention: attention);
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      const ask = AcpPendingAsk(
        questions: [
          AiAskUserQuestion(
            question: 'Mode?',
            options: [AiAskUserOption(label: 'Agent')],
          ),
        ],
        toolCallId: 'ask-1',
      );
      runtime.clientRequestsController.add(ask);
      await pumpEventQueue();

      expect(cubit.state.pendingClient, same(ask));
      expect(cubit.state.pendingPermission, isNull);
      expect(
        attention.state.attentionFor(sessionId: 's1', memberId: 'acp'),
        AgentSeatAttention.waiting,
      );

      await cubit.answerAsk(const AcpAskHoldReply.skipped());
      expect(cubit.state.pendingClient, isNull);
      expect(runtime.lastAskReply?.skipped, isTrue);
      expect(
        attention.state.attentionFor(sessionId: 's1', memberId: 'acp'),
        AgentSeatAttention.working,
      );
      await cubit.close();
      await attention.close();
    },
  );

  test(
    'cancelTurn while ask pending clears pendingClient and cancels runtime',
    () async {
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      runtime.clientRequestsController.add(
        const AcpPendingAsk(
          questions: [
            AiAskUserQuestion(
              question: 'Mode?',
              options: [AiAskUserOption(label: 'Agent')],
            ),
          ],
          toolCallId: 'ask-1',
        ),
      );
      await pumpEventQueue();
      expect(cubit.state.pendingClient, isA<AcpPendingAsk>());

      cubit.cancelTurn();
      expect(cubit.state.pendingClient, isNull);
      expect(runtime.cancelled, isTrue);
      await cubit.close();
    },
  );

  test('publishes changed messages to the ACP content stream', () async {
    final fs = InMemoryFilesystem();
    final transcript = AcpChatTranscriptWriter(fs: fs, path: '/tp/acp.jsonl');
    final cubit = bootCubit(transcript: transcript);
    final chunks = <SessionContentStreamChunk>[];
    final sub = SessionContentStreamBus.stream.listen(chunks.add);
    addTearDown(sub.cancel);

    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    expect(cubit.sendPrompt('hello'), isTrue);
    await pumpEventQueue();

    expect(chunks, isNotEmpty);
    final result = applyAcpChatTranscriptDelta(
      current: const [],
      jsonl: chunks.last.payload,
    );
    expect(result.replaceAll, isFalse);
    expect(
      result.messages.any((message) => message.role == AiRole.user),
      isTrue,
    );
    // A personal ACP seat publishes the empty member id so the mobile history
    // seat (also keyed by '') accepts the live patch.
    expect(chunks.last.memberId, '');
    await cubit.close();
  });

  test('todo merge vs replace folds TodoWrite parts and persists', () async {
    final fs = InMemoryFilesystem();
    final transcript = AcpChatTranscriptWriter(fs: fs, path: '/tp/acp.jsonl');
    final cubit = bootCubit(transcript: transcript);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    runtime.emit(
      const AcpTodoListUpdate(
        AcpTodoListNotification(
          todos: [
            AcpTodoItem(id: 'a', content: 'A', status: 'pending'),
            AcpTodoItem(id: 'b', content: 'B', status: 'pending'),
          ],
          merge: false,
        ),
      ),
    );
    await pumpEventQueue();

    runtime.emit(
      const AcpTodoListUpdate(
        AcpTodoListNotification(
          todos: [
            AcpTodoItem(id: 'a', content: '', status: 'completed'),
            AcpTodoItem(id: 'c', content: 'C', status: 'in_progress'),
          ],
          merge: true,
        ),
      ),
    );
    await pumpEventQueue();

    final part = cubit.state.messages.single.parts.single as AiToolCallPart;
    expect(part.toolName, 'TodoWrite');
    expect(part.category, AiToolCallCategory.task);
    expect(part.status, AiToolCallStatus.complete);
    expect(part.args?['merge'], isTrue);
    expect(part.args?['todos'], [
      {'id': 'a', 'content': 'A', 'status': 'completed'},
      {'id': 'b', 'content': 'B', 'status': 'pending'},
      {'id': 'c', 'content': 'C', 'status': 'in_progress'},
    ]);

    final loaded = await transcript.loadMessages();
    expect(loaded, hasLength(1));
    expect(
      loaded.single.parts.whereType<AiToolCallPart>().single.toolName,
      'TodoWrite',
    );
    await cubit.close();
  });

  test('plan update folds a snapshot TodoWrite part and persists', () async {
    final fs = InMemoryFilesystem();
    final transcript = AcpChatTranscriptWriter(fs: fs, path: '/tp/acp.jsonl');
    final cubit = bootCubit(transcript: transcript);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    runtime.emit(
      const AcpPlan(
        entries: [
          AcpPlanEntry(
            content: 'Read the tab code',
            priority: AcpPlanEntryPriority.high,
            status: AcpPlanEntryStatus.completed,
          ),
          AcpPlanEntry(
            content: 'Patch the sizing',
            priority: AcpPlanEntryPriority.medium,
            status: AcpPlanEntryStatus.inProgress,
          ),
        ],
      ),
    );
    await pumpEventQueue();

    final part = cubit.state.messages.single.parts.single as AiToolCallPart;
    expect(part.toolName, 'TodoWrite');
    expect(part.category, AiToolCallCategory.task);
    expect(part.args?['merge'], isFalse);
    expect(part.args?['todos'], [
      {'id': '1', 'content': 'Read the tab code', 'status': 'completed'},
      {'id': '2', 'content': 'Patch the sizing', 'status': 'in_progress'},
    ]);

    final loaded = await transcript.loadMessages();
    expect(loaded.single.parts.whereType<AiToolCallPart>().single.args, {
      'todos': [
        {'id': '1', 'content': 'Read the tab code', 'status': 'completed'},
        {'id': '2', 'content': 'Patch the sizing', 'status': 'in_progress'},
      ],
      'merge': false,
    });
    await cubit.close();
  });

  test(
    'CodeBuddy task frames produce one titled, correlated board task',
    () async {
      final cubit = bootCubit();
      await cubit.start(
        executable: 'codebuddy',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );

      // Real CodeBuddy shape: args stream in, then the call completes and
      // reports the created id in rawOutput; TaskUpdate references that id.
      runtime.emit(
        const AcpToolCallUpdate(
          toolCallId: 'c1',
          title: 'TaskCreate',
          status: AcpToolCallStatus.inProgress,
          args: {},
        ),
      );
      runtime.emit(
        const AcpToolCallUpdate(
          toolCallId: 'c1',
          args: {
            'activeForm': 'Writing implementation plan',
            'subject': 'Write implementation plan',
          },
        ),
      );
      runtime.emit(
        const AcpToolCallUpdate(
          toolCallId: 'c1',
          status: AcpToolCallStatus.completed,
          result: 'Task #6 created successfully: Write implementation plan',
        ),
      );
      runtime.emit(
        const AcpToolCallUpdate(
          toolCallId: 'u1',
          title: 'TaskUpdate',
          status: AcpToolCallStatus.inProgress,
          args: {},
        ),
      );
      runtime.emit(
        const AcpToolCallUpdate(
          toolCallId: 'u1',
          args: {'taskId': '6', 'status': 'completed'},
          status: AcpToolCallStatus.completed,
        ),
      );
      await pumpEventQueue();

      final board = reduceCliTaskBoard(cubit.state.messages);
      expect(
        board.totalCount,
        1,
        reason: 'the update must not add a placeholder',
      );
      expect(board.tasks.single.subject, 'Write implementation plan');
      expect(board.tasks.single.status, CliTaskStatus.completed);
      await cubit.close();
    },
  );

  test(
    'generic launch failure → launchFailed kind + localized copy (not raw)',
    () async {
      runtime.startError = StateError('ProcessException: gemini not found');
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );

      expect(cubit.state.phase, AcpChatPhase.ended);
      expect(cubit.state.error?.kind, AcpChatErrorKind.launchFailed);
      final message = cubit.state.messages.single;
      expect(message.role, AiRole.system);
      expect(
        (message.parts.single as AiTextPart).text,
        'Failed to start the agent',
      );
      // The raw exception text must not leak into the user-facing message.
      expect(
        (message.parts.single as AiTextPart).text,
        isNot(contains('ProcessException')),
      );
      await cubit.close();
    },
  );

  test(
    'missing ACP adapter → launchFailedAdapter kind + adapter copy',
    () async {
      runtime.startError = const AcpAdapterMissingException(
        'agy_acp_server.par',
      );
      final cubit = bootCubit();
      await cubit.start(
        executable: 'agy',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );

      expect(cubit.state.phase, AcpChatPhase.ended);
      expect(cubit.state.error?.kind, AcpChatErrorKind.launchFailedAdapter);
      final message = cubit.state.messages.single;
      expect(message.role, AiRole.system);
      expect((message.parts.single as AiTextPart).text, 'Adapter missing');
      await cubit.close();
    },
  );

  test(
    'authenticate TimeoutException uses generic launch-failed copy',
    () async {
      runtime.startError = TimeoutException(
        'Request "authenticate" timed out',
        const Duration(seconds: 30),
      );
      final cubit = bootCubit();
      await cubit.start(
        executable: 'cursor-agent',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );

      expect(cubit.state.phase, AcpChatPhase.ended);
      expect(cubit.state.error?.kind, AcpChatErrorKind.launchFailed);
      expect(
        (cubit.state.messages.single.parts.single as AiTextPart).text,
        'Failed to start the agent',
      );
      await cubit.close();
    },
  );

  test(
    'session/new RpcError → launchFailed kind + sessionOpenFailed copy with reason',
    () async {
      runtime.startError = acpd.RpcError(
        code: -32603,
        message: 'Internal error',
        data: {'message': 'Failed to initialize session services'},
      );
      final cubit = bootCubit();
      await cubit.start(
        executable: 'cursor-agent',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );

      expect(cubit.state.phase, AcpChatPhase.ended);
      expect(cubit.state.error?.kind, AcpChatErrorKind.launchFailed);
      expect(
        (cubit.state.messages.single.parts.single as AiTextPart).text,
        'Failed to open the session: Failed to initialize session services',
      );
      await cubit.close();
    },
  );

  test(
    'session/new RpcError without useful data → sessionOpenFailed copy only',
    () async {
      runtime.startError = const acpd.RpcError(
        code: -32603,
        message: 'Internal error',
      );
      final cubit = bootCubit();
      await cubit.start(
        executable: 'cursor-agent',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );

      expect(cubit.state.phase, AcpChatPhase.ended);
      expect(cubit.state.error?.kind, AcpChatErrorKind.launchFailed);
      expect(
        (cubit.state.messages.single.parts.single as AiTextPart).text,
        'Failed to open the session',
      );
      await cubit.close();
    },
  );

  test('session/new auth-required RpcError → notLoggedIn copy', () async {
    runtime.startError = acpd.RpcError(
      code: acpd.ErrorCode.authRequired.code,
      message: 'Authentication required: Authentication is required.',
    );
    final cubit = bootCubit();
    await cubit.start(
      executable: 'qodercli',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    expect(cubit.state.phase, AcpChatPhase.ended);
    // No credential capability is injected here, so the recovery cannot mint
    // a lease and the failure is terminal — but it is its own kind, because
    // the remedy is signing in rather than retrying the launch.
    expect(cubit.state.error?.kind, AcpChatErrorKind.authRequired);
    expect(
      (cubit.state.messages.single.parts.single as AiTextPart).text,
      'Not logged in',
    );
    await cubit.close();
  });

  test('sendPrompt guards concurrent turns (sequential only)', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    expect(cubit.sendPrompt('first'), isTrue);
    expect(cubit.state.inTurn, isTrue);
    expect(cubit.sendPrompt('second'), isFalse);
    await pumpEventQueue();
    expect(runtime.prompts, ['first']);
    expect(cubit.state.messages.single.role, AiRole.user);
    expect(
      (cubit.state.messages.single.parts.single as AiTextPart).text,
      'first',
    );

    runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
    await pumpEventQueue();
    expect(cubit.state.inTurn, isFalse);
    expect(cubit.sendPrompt('second'), isTrue);
    await pumpEventQueue();
    expect(runtime.prompts, ['first', 'second']);
    await cubit.close();
  });

  test(
    'turn checkpoint runs after persist when the prompt turn idles',
    () async {
      final checkpoints = <String>[];
      final saveStarted = Completer<void>();
      final releaseSave = Completer<void>();
      final fs = InMemoryFilesystem();
      final transcript = _GatedSaveTranscript(
        fs: fs,
        path: '/tp/acp.jsonl',
        gateForSave: (count) => count >= 2 ? releaseSave : null,
        onSave: (count) {
          if (count >= 2 && !saveStarted.isCompleted) saveStarted.complete();
        },
      );
      final cubit = AcpChatRuntimeCubit(
        runtime: runtime,
        sessionId: 's1',
        tool: const AgentId('gemini'),
        transcript: transcript,
        onTurnCheckpoint: (id, _, _) async => checkpoints.add(id),
      )..ensureStrings(_testStrings);

      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      cubit.sendPrompt('hi');
      await pumpEventQueue();
      expect(cubit.state.inTurn, isTrue);
      expect(checkpoints, isEmpty);

      runtime.emit(
        const AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'Hello',
          isThought: false,
        ),
      );
      runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
      await saveStarted.future;
      expect(cubit.state.inTurn, isTrue);
      expect(checkpoints, isEmpty);

      releaseSave.complete();
      await pumpEventQueue();
      expect(cubit.state.inTurn, isFalse);
      expect(cubit.state.phase, AcpChatPhase.idle);
      expect(checkpoints, [cubit.state.messages.last.id]);
      await cubit.close();
    },
  );

  test('the turn checkpoint carries the user message that opened it', () async {
    final cubit = bootCubit();
    String? seenLast;
    String? seenUser;
    String? seenNative;
    cubit.onTurnCheckpoint = (messageId, userMessageId, nativeSessionId) async {
      seenLast = messageId;
      seenUser = userMessageId;
      seenNative = nativeSessionId;
    };
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    cubit.debugSetMessagesForTest(const [
      AiMessage(
        id: 'u1',
        role: AiRole.user,
        parts: [AiTextPart(text: 'hi')],
      ),
      AiMessage(
        id: 'a1',
        role: AiRole.assistant,
        parts: [AiTextPart(text: 'yo')],
      ),
    ]);
    await cubit.debugEndTurnForTest();

    expect(seenLast, 'a1');
    expect(seenUser, 'u1');
    // The agent session id rides along so a rewind can load this turn's
    // session on the live process instead of relaunching the agent.
    expect(seenNative, 'acp-session-1');
    await cubit.close();
  });

  test('turn stays in flight until the checkpoint callback finishes', () async {
    final release = Completer<void>();
    final started = Completer<void>();
    final cubit = bootCubit(
      onTurnCheckpoint: (_, _, _) async {
        if (!started.isCompleted) started.complete();
        await release.future;
      },
    );
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    cubit.sendPrompt('hi');
    await pumpEventQueue();
    runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
    await started.future;

    expect(cubit.state.inTurn, isTrue);

    release.complete();
    await pumpEventQueue();
    expect(cubit.state.inTurn, isFalse);
    await cubit.close();
  });

  test('process exit → inline crash message + ended phase', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    cubit.handleProcessExited(1);

    expect(cubit.state.phase, AcpChatPhase.ended);
    expect(cubit.state.error?.kind, AcpChatErrorKind.processExited);
    final message = cubit.state.messages.single;
    expect(message.role, AiRole.system);
    expect((message.parts.single as AiTextPart).text, contains('1'));
    // Ended runtime must not accept further prompts.
    expect(cubit.sendPrompt('late'), isFalse);
    await cubit.close();
  });

  test(
    'agent exit watcher: transport exit after start → crash message + ended',
    () async {
      runtime.agentExit = Completer<int>();
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      expect(cubit.state.phase, AcpChatPhase.ready);

      // Mid-turn crash: the watcher must fire without any other signal.
      cubit.sendPrompt('do something');
      runtime.agentExit!.complete(1);
      await pumpEventQueue();

      expect(cubit.state.phase, AcpChatPhase.ended);
      expect(cubit.state.error?.kind, AcpChatErrorKind.processExited);
      final message = cubit.state.messages.last;
      expect(message.role, AiRole.system);
      expect((message.parts.single as AiTextPart).text, contains('1'));
      expect(cubit.state.inTurn, isFalse);
      expect(cubit.state.pendingPermission, isNull);
      // Ended runtime must not accept further prompts.
      expect(cubit.sendPrompt('next'), isFalse);
      await cubit.close();
    },
  );

  test(
    'agent exit watcher: no exit future → watcher inert (start unaffected)',
    () async {
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      // No agentExit completer — the watcher must not have ended anything.
      expect(cubit.state.phase, AcpChatPhase.ready);
      await cubit.close();
    },
  );

  test('messages are recorded into the app-side transcript store', () async {
    final fs = InMemoryFilesystem();
    final transcript = AcpChatTranscriptWriter(fs: fs, path: '/tp/acp.jsonl');
    final cubit = bootCubit(transcript: transcript);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    cubit.sendPrompt('hi');
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'Hello',
        isThought: false,
      ),
    );
    runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
    await pumpEventQueue();

    final loaded = await transcript.loadMessages();
    expect(loaded, hasLength(2));
    expect((loaded[0].parts.single as AiTextPart).text, 'hi');
    expect((loaded[1].parts.single as AiTextPart).text, 'Hello');
    final snapshot = fs.files['/tp/acp.jsonl'] ?? '';
    expect(snapshot, contains('"v":2'));
    expect(snapshot, contains('"type":"user"'));
    expect(snapshot, contains('"type":"assistant"'));
    expect(snapshot, isNot(contains('"type":"chunk"')));
    expect(snapshot, isNot(contains('"type":"stop"')));
    await cubit.close();
  });

  test('start hydrates prior transcript into messages', () async {
    final fs = InMemoryFilesystem();
    final transcript = AcpChatTranscriptWriter(fs: fs, path: '/tp/acp.jsonl');
    final live = bootCubit(transcript: transcript);
    await live.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    live.sendPrompt('hi');
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'Hello',
        isThought: false,
      ),
    );
    runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
    await pumpEventQueue();
    final liveShape = _messageShape(live.state.messages);
    await live.close();

    await runtime.updatesController.close();
    await runtime.permissionsController.close();
    await runtime.clientRequestsController.close();
    runtime = _FakeAcpRuntime();
    final restored = bootCubit(transcript: transcript);
    await restored.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    expect(_messageShape(restored.state.messages), liveShape);
    await restored.close();
  });

  test('hydrated history suppresses the handshake not-logged-in row', () async {
    final fs = InMemoryFilesystem();
    final transcript = AcpChatTranscriptWriter(fs: fs, path: '/tp/acp.jsonl');
    await transcript.saveMessages([
      AiMessage(
        id: 'acp-u-old',
        role: AiRole.user,
        parts: const [AiTextPart(text: 'hi')],
      ),
      AiMessage(
        id: 'acp-a-old',
        role: AiRole.assistant,
        parts: const [AiTextPart(text: 'Hello')],
      ),
    ]);
    runtime.lastAuthNotice = const AcpAuthNotice(
      loggedIn: false,
      message: 'Not logged in',
    );
    final cubit = bootCubit(transcript: transcript);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    await pumpEventQueue();
    expect(cubit.state.messages, hasLength(2));
    expect(cubit.state.messages[0].role, AiRole.user);
    expect(cubit.state.messages[1].role, AiRole.assistant);
    await cubit.close();
  });

  test(
    'start keeps an in-memory landing prompt after hydrating history',
    () async {
      final fs = InMemoryFilesystem();
      final transcript = AcpChatTranscriptWriter(fs: fs, path: '/tp/acp.jsonl');
      await transcript.saveMessages([
        AiMessage(
          id: 'acp-u-old',
          role: AiRole.user,
          parts: const [AiTextPart(text: 'old')],
        ),
        AiMessage(
          id: 'acp-a-old',
          role: AiRole.assistant,
          parts: const [AiTextPart(text: 'prior')],
        ),
      ]);
      final cubit = bootCubit(transcript: transcript);
      expect(cubit.sendPrompt('next'), isTrue);
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      expect(cubit.state.messages, hasLength(3));
      expect((cubit.state.messages[0].parts.single as AiTextPart).text, 'old');
      expect(
        (cubit.state.messages[1].parts.single as AiTextPart).text,
        'prior',
      );
      expect(
        (cubit.state.messages.last.parts.single as AiTextPart).text,
        'next',
      );
      await cubit.close();
    },
  );

  test('streaming chunks do not rewrite the snapshot until stop', () async {
    final fs = InMemoryFilesystem();
    final transcript = AcpChatTranscriptWriter(fs: fs, path: '/tp/acp.jsonl');
    final cubit = bootCubit(transcript: transcript);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    cubit.sendPrompt('hi');
    await pumpEventQueue();
    final afterUser = await transcript.loadMessages();
    expect(afterUser, hasLength(1));

    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'Hel',
        isThought: false,
      ),
    );
    await pumpEventQueue();
    final afterChunk = await transcript.loadMessages();
    expect(afterChunk, hasLength(1));
    expect(afterChunk.single.role, AiRole.user);

    runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
    await pumpEventQueue();
    final afterStop = await transcript.loadMessages();
    expect(afterStop, hasLength(2));
    expect((afterStop.last.parts.single as AiTextPart).text, 'Hel');
    await cubit.close();
  });

  test('tool call updates rewrite the snapshot', () async {
    final fs = InMemoryFilesystem();
    final transcript = AcpChatTranscriptWriter(fs: fs, path: '/tp/acp.jsonl');
    final cubit = bootCubit(transcript: transcript);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    cubit.sendPrompt('hi');
    runtime.emit(
      const AcpToolCallUpdate(
        toolCallId: 't1',
        title: 'Read',
        status: AcpToolCallStatus.completed,
      ),
    );
    await pumpEventQueue();
    final loaded = await transcript.loadMessages();
    expect(loaded, hasLength(2));
    final tool = loaded.last.parts.whereType<AiToolCallPart>().single;
    expect(tool.toolCallId, 't1');
    expect(tool.status, AiToolCallStatus.complete);
    await cubit.close();
  });

  test(
    'failed hydrate on close skips persist and still closes runtime',
    () async {
      const path = '/tp/acp.jsonl';
      final fs = _ThrowingReadFilesystem(throwPath: path);
      final transcript = AcpChatTranscriptWriter(fs: fs, path: path);
      await transcript.saveMessages([
        AiMessage(
          id: 'acp-u-old',
          role: AiRole.user,
          parts: const [AiTextPart(text: 'seeded-user')],
        ),
      ]);
      final seededSnapshot = fs.files[path] ?? '';

      final cubit = bootCubit(transcript: transcript);
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      expect(cubit.state.historyHydrated, isTrue);
      expect(runtime.started, isTrue);

      await cubit.close();
      expect(runtime.closed, isTrue);
      expect(fs.files[path], seededSnapshot);
    },
  );

  test(
    'close during in-flight hydrate does not wipe seeded transcript',
    () async {
      const path = '/tp/acp.jsonl';
      final gate = Completer<void>();
      final fs = _DelayedReadFilesystem(delayPath: path, gate: gate);
      final transcript = AcpChatTranscriptWriter(fs: fs, path: path);
      await transcript.saveMessages([
        AiMessage(
          id: 'acp-u-old',
          role: AiRole.user,
          parts: const [AiTextPart(text: 'seeded-user')],
        ),
        AiMessage(
          id: 'acp-a-old',
          role: AiRole.assistant,
          parts: const [AiTextPart(text: 'seeded-assistant')],
        ),
      ]);

      final cubit = bootCubit(transcript: transcript);
      final started = cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      final closed = cubit.close();
      if (!gate.isCompleted) gate.complete();
      await closed;

      final loaded = await transcript.loadMessages();
      expect(
        loaded.any(
          (m) =>
              m.role == AiRole.user &&
              m.parts.whereType<AiTextPart>().map((p) => p.text).join() ==
                  'seeded-user',
        ),
        isTrue,
      );
      expect(
        loaded.any(
          (m) =>
              m.role == AiRole.assistant &&
              m.parts.whereType<AiTextPart>().map((p) => p.text).join() ==
                  'seeded-assistant',
        ),
        isTrue,
      );
      await started;
    },
  );

  test('intentional close does not record a process-exited crash', () async {
    runtime.agentExit = Completer<int>();
    final fs = InMemoryFilesystem();
    final transcript = AcpChatTranscriptWriter(fs: fs, path: '/tp/acp.jsonl');
    final cubit = bootCubit(transcript: transcript);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    cubit.sendPrompt('hi');
    await pumpEventQueue();
    await cubit.close();
    await pumpEventQueue();

    expect(cubit.state.phase, isNot(AcpChatPhase.ended));
    final loaded = await transcript.loadMessages();
    expect(
      loaded.any((m) {
        if (m.role != AiRole.system) return false;
        final text = m.parts.whereType<AiTextPart>().map((p) => p.text).join();
        return text.contains('exited') || text.contains('退出');
      }),
      isFalse,
    );
    expect(
      loaded.any(
        (m) =>
            m.role == AiRole.user &&
            m.parts.whereType<AiTextPart>().map((p) => p.text).join() == 'hi',
      ),
      isTrue,
    );
  });

  test(
    'stop stamps attention done only after inTurn is already false',
    () async {
      final inTurnWhenDone = <bool>[];
      late AcpChatRuntimeCubit cubit;
      final attention = _InTurnSamplingAttention(
        inTurn: () => cubit.state.inTurn,
        onDone: inTurnWhenDone.add,
      );
      cubit = bootCubit(attention: attention);
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      cubit.sendPrompt('do work');
      await pumpEventQueue();
      expect(cubit.state.inTurn, isTrue);

      runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
      await pumpEventQueue();

      expect(cubit.state.inTurn, isFalse);
      expect(
        inTurnWhenDone,
        everyElement(isFalse),
        reason:
            'ChatCubit recomputes sessionActivities synchronously from the '
            'attention done stamp. If inTurn is still true at that moment, '
            'History stays 运行中 until the next idle-watch tick.',
      );
      await cubit.close();
    },
  );

  test('dispatch marks attention working; stop marks it done', () async {
    final attention = AgentAttentionCubit(pruneInterval: null);
    final cubit = bootCubit(attention: attention);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    expect(
      attention.state.attentionFor(sessionId: 's1', memberId: 'acp'),
      AgentSeatAttention.done,
    );

    cubit.sendPrompt('do work');
    await pumpEventQueue();
    expect(
      attention.state.attentionFor(sessionId: 's1', memberId: 'acp'),
      AgentSeatAttention.working,
    );

    runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
    await pumpEventQueue();
    expect(
      attention.state.attentionFor(sessionId: 's1', memberId: 'acp'),
      AgentSeatAttention.done,
    );
    await cubit.close();
    await attention.close();
  });

  test('close cancels subscriptions and closes the runtime', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    await cubit.close();
    expect(runtime.closed, isTrue);
    // A late stop event after close must not throw or resurrect state.
    runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
    await pumpEventQueue();
    expect(cubit.state.phase, AcpChatPhase.ready);
  });

  test(
    'syncHistory merges out-of-turn messages into the live transcript',
    () async {
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      await pumpEventQueue();
      cubit.sendPrompt('run the suite');
      await pumpEventQueue();
      runtime.emit(
        const AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'Started',
          isThought: false,
        ),
      );
      runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
      await pumpEventQueue();
      expect(cubit.state.messages, hasLength(2));

      runtime.historyUpdates = const [
        AcpMessageChunk(
          role: AcpRole.user,
          content: 'run the suite',
          isThought: false,
        ),
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'Started',
          isThought: false,
        ),
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: '\n\nAll tests passed',
          isThought: false,
        ),
      ];
      await cubit.syncHistory();

      // Contiguous out-of-turn assistant chunks merge into the live bubble, so
      // the missed summary lands without opening a duplicate message.
      expect(cubit.state.messages, hasLength(2));
      expect(_textOf(cubit.state.messages.last), 'Started\n\nAll tests passed');
      final mergedId = cubit.state.messages.last.id;

      // Idempotent: a second reconcile keeps the local id and content.
      await cubit.syncHistory();
      expect(cubit.state.messages, hasLength(2));
      expect(cubit.state.messages.last.id, mergedId);
      expect(_textOf(cubit.state.messages.last), 'Started\n\nAll tests passed');
      await cubit.close();
    },
  );

  test(
    'syncHistory keeps split live prose when the replay adds text',
    () async {
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      await pumpEventQueue();
      cubit.sendPrompt('run the suite');
      await pumpEventQueue();
      final first = 'A' * 5000;
      final second = 'B' * 5000;
      runtime.emit(
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: '$first\n\n$second',
          isThought: false,
        ),
      );
      runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
      await pumpEventQueue();
      expect(cubit.state.messages.last.parts.length, greaterThan(1));

      runtime.historyUpdates = [
        const AcpMessageChunk(
          role: AcpRole.user,
          content: 'run the suite',
          isThought: false,
        ),
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: '$first\n\n$second\n\nAll tests passed',
          isThought: false,
        ),
      ];
      await cubit.syncHistory();

      // The replay's single text part must win over the live split shape: the
      // old part-count check would have mistaken it for stale content.
      expect(
        _textOf(cubit.state.messages.last),
        '$first\n\n$second\n\nAll tests passed',
      );
      await cubit.close();
    },
  );

  test('syncHistory keeps local rows when the replay has no anchor', () async {
    final fs = InMemoryFilesystem();
    const path = '/tp/acp-transcript.jsonl';
    final transcript = AcpChatTranscriptWriter(fs: fs, path: path);
    await transcript.saveMessages([
      AiMessage(
        id: 'u1',
        role: AiRole.user,
        parts: [AiTextPart(text: 'hi')],
      ),
      AiMessage(
        id: 'a1',
        role: AiRole.assistant,
        parts: [AiTextPart(text: 'hello')],
      ),
      AiMessage(
        id: 'u2',
        role: AiRole.user,
        parts: [AiTextPart(text: 'next')],
      ),
      AiMessage(
        id: 'a2',
        role: AiRole.assistant,
        parts: [AiTextPart(text: 'working')],
      ),
    ]);
    final cubit = bootCubit(transcript: transcript);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    await pumpEventQueue();
    expect(cubit.state.messages.map((message) => message.id), [
      'u1',
      'a1',
      'u2',
      'a2',
    ]);

    // The agent rewrote the final answer, so the local tail (a2) is not an
    // anchor. The local transcript is the UI source of truth: every local row
    // survives with its id, and only the replayed content it lacks is appended.
    runtime.historyUpdates = const [
      AcpMessageChunk(role: AcpRole.user, content: 'hi', isThought: false),
      AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'hello',
        isThought: false,
      ),
      AcpMessageChunk(role: AcpRole.user, content: 'next', isThought: false),
      AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'done',
        isThought: false,
      ),
    ];
    await cubit.syncHistory();
    await pumpEventQueue();

    expect(cubit.state.messages, hasLength(5));
    expect(cubit.state.messages.take(4).map((message) => message.id), [
      'u1',
      'a1',
      'u2',
      'a2',
    ]);
    expect(_textOf(cubit.state.messages[3]), 'working');
    expect(_textOf(cubit.state.messages.last), 'done');
    expect(await _dropRecords(fs, path), isEmpty);
    await cubit.close();
  });

  test('syncHistory never drops local history on a compacted replay', () async {
    final fs = InMemoryFilesystem();
    const path = '/tp/acp-transcript.jsonl';
    final transcript = AcpChatTranscriptWriter(fs: fs, path: path);
    await transcript.saveMessages([
      AiMessage(
        id: 'u1',
        role: AiRole.user,
        parts: [AiTextPart(text: 'hi')],
      ),
      AiMessage(
        id: 'a1',
        role: AiRole.assistant,
        parts: [AiTextPart(text: 'hello')],
      ),
      AiMessage(
        id: 'u2',
        role: AiRole.user,
        parts: [AiTextPart(text: 'next')],
      ),
      AiMessage(
        id: 'a2',
        role: AiRole.assistant,
        parts: [AiTextPart(text: 'working')],
      ),
    ]);
    final cubit = bootCubit(transcript: transcript);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    await pumpEventQueue();

    // CodeBuddy auto-compacts at ~92% of its window; the next `session/load`
    // replays only the compaction summary plus the continuation turn. That
    // shrunk view must not be mistaken for a correction of the transcript.
    runtime.historyUpdates = const [
      AcpMessageChunk(
        role: AcpRole.assistant,
        content:
            '<conversation_history_summary>Earlier turns were compacted.'
            '</conversation_history_summary>',
        isThought: false,
      ),
      AcpMessageChunk(role: AcpRole.user, content: 'next', isThought: false),
      AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'finished',
        isThought: false,
      ),
    ];
    await cubit.syncHistory();
    await pumpEventQueue();

    expect(cubit.state.messages.take(4).map((message) => message.id), [
      'u1',
      'a1',
      'u2',
      'a2',
    ]);
    expect(cubit.state.messages, hasLength(6));
    expect(
      cubit.state.messages[4].parts.whereType<AiTextPart>().single.text,
      contains('<conversation_history_summary>'),
    );
    expect(_textOf(cubit.state.messages.last), 'finished');
    expect(await _dropRecords(fs, path), isEmpty);

    // A second reconcile sees the same summary; it must not duplicate it.
    await cubit.syncHistory();
    await pumpEventQueue();
    expect(cubit.state.messages, hasLength(6));
    expect(await _dropRecords(fs, path), isEmpty);
    await cubit.close();
  });

  test(
    'syncHistory does not duplicate a compacted replay already in the local turn',
    () async {
      final fs = InMemoryFilesystem();
      const path = '/tp/acp-transcript.jsonl';
      final transcript = AcpChatTranscriptWriter(fs: fs, path: path);
      // A live turn keeps its post-compaction continuation in the same message
      // as the inline compaction divider, so the local text ends with the
      // replayed continuation.
      await transcript.saveMessages([
        AiMessage(
          id: 'u1',
          role: AiRole.user,
          parts: [AiTextPart(text: 'fix the purity test')],
        ),
        AiMessage(
          id: 'a1',
          role: AiRole.assistant,
          parts: [
            AiTextPart(text: 'Splitting the file now.'),
            AiCompactionPart(
              compactionId: 'compact-live',
              status: AiCompactionStatus.completed,
              summary: 'earlier turns',
            ),
            AiTextPart(text: 'The fix is pushed. Waiting on the verify run.'),
          ],
        ),
      ]);
      final cubit = bootCubit(transcript: transcript);
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      await pumpEventQueue();
      expect(cubit.state.messages, hasLength(2));

      // `session/load` replays only the compaction summary plus the
      // continuation, under a different compaction id than the live broadcast.
      // The local message already shows both, so nothing may be appended.
      runtime.historyUpdates = const [
        AcpCompactionUpdate(
          compactionId: 'compact-replay',
          status: AcpCompactionStatus.completed,
          summary: 'earlier turns',
        ),
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'The fix is pushed. Waiting on the verify run.',
          isThought: false,
        ),
      ];
      await cubit.syncHistory();
      await pumpEventQueue();

      expect(cubit.state.messages, hasLength(2));
      expect(cubit.state.messages.last.id, 'a1');
      final dividers = cubit.state.messages.last.parts
          .whereType<AiCompactionPart>()
          .toList();
      expect(dividers, hasLength(1));
      expect(dividers.single.compactionId, 'compact-live');
      await cubit.close();
    },
  );

  test('history replay never re-appends usage samples', () async {
    final fs = InMemoryFilesystem();
    final transcript = AcpChatTranscriptWriter(
      fs: fs,
      path: '/tp/acp.jsonl',
      usagePath: '/tp/tool/acp-usage.jsonl',
    );
    final cubit = bootCubit(transcript: transcript);
    await cubit.start(
      executable: 'agy_acp_server.par',
      sessionToolDir: '/tp/tool',
      workingDirectory: '/w',
    );
    await pumpEventQueue();

    // A `session/load` replay re-sends usage samples that were already
    // captured live; minting a fresh sequence here would duplicate them with
    // request ids the collector cannot dedupe.
    runtime.historyUpdates = const [
      AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'replayed',
        isThought: false,
      ),
      AcpUsageUpdate(used: 4096, size: 1048576),
    ];
    await cubit.syncHistory();
    await pumpEventQueue();

    expect(await fs.readString('/tp/tool/acp-usage.jsonl'), isNull);

    // A live sample is persisted exactly once and still adds no chat row.
    runtime.emit(const AcpUsageUpdate(used: 8192, size: 1048576));
    await pumpEventQueue();
    await pumpEventQueue();

    final raw = await fs.readString('/tp/tool/acp-usage.jsonl');
    final lines = const LineSplitter().convert(raw!.trim());
    expect(lines, hasLength(1));
    final record = Map<String, Object?>.from(jsonDecode(lines.single) as Map);
    expect(record['used'], 8192);
    expect(record['size'], 1048576);
    expect(
      cubit.state.messages,
      hasLength(1),
      reason: 'only the replayed assistant message; usage adds none',
    );
    expect(_textOf(cubit.state.messages.last), 'replayed');
    await cubit.close();
  });

  test('syncHistory is a no-op while a turn is in flight', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    await pumpEventQueue();
    final callsBefore = runtime.loadHistoryCalls;
    runtime.historyUpdates = const [
      AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'missed',
        isThought: false,
      ),
    ];
    cubit.sendPrompt('keep working');
    await pumpEventQueue();
    await cubit.syncHistory();
    expect(runtime.loadHistoryCalls, callsBefore);
    expect(cubit.state.inTurn, isTrue);
    runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
    await pumpEventQueue();
    await cubit.close();
  });

  test(
    'background tool call reconciles on the out-of-turn stop',
    () async {
      final cubit = AcpChatRuntimeCubit(
        runtime: runtime,
        sessionId: 's1',
        tool: const AgentId('gemini'),
        backgroundSyncWindow: const Duration(minutes: 1),
      )..ensureStrings(_testStrings);
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      await pumpEventQueue();

      const running = <AcpSessionUpdate>[
        AcpMessageChunk(role: AcpRole.user, content: 'run', isThought: false),
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'Started',
          isThought: false,
        ),
        AcpToolCallUpdate(
          toolCallId: 'bg-1',
          title: 'run_tests',
          status: AcpToolCallStatus.pending,
          background: true,
        ),
      ];
      runtime.historyUpdates = running;

      cubit.sendPrompt('run');
      await pumpEventQueue();
      runtime.emit(
        const AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'Started',
          isThought: false,
        ),
      );
      runtime.emit(
        const AcpToolCallUpdate(
          toolCallId: 'bg-1',
          title: 'run_tests',
          status: AcpToolCallStatus.pending,
          background: true,
        ),
      );
      await pumpEventQueue();
      runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
      await pumpEventQueue();

      // The watch is event-driven: while the shell is still running, no
      // history request is made.
      final callsWhileRunning = runtime.loadHistoryCalls;
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await pumpEventQueue();
      expect(runtime.loadHistoryCalls, callsWhileRunning);
      expect(
        _textOf(cubit.state.messages.last),
        isNot(contains('All tests passed')),
      );

      // The shell finished and the agent reports the end of its follow-up
      // run: one reconcile picks the summary up.
      runtime.historyUpdates = const [
        ...running,
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: '\n\nAll tests passed',
          isThought: false,
        ),
      ];
      runtime.emit(const AcpOutOfTurnStop(kind: AcpStopKind.endTurn));
      await pumpEventQueue();
      await pumpEventQueue();

      expect(runtime.loadHistoryCalls, callsWhileRunning + 1);
      expect(_textOf(cubit.state.messages.last), contains('All tests passed'));
      await cubit.close();
    },
  );

  test(
    'start reconciles a stale transcript against the agent history',
    () async {
      final fs = InMemoryFilesystem();
      final transcript = AcpChatTranscriptWriter(fs: fs, path: '/tp/acp.jsonl');
      await transcript.saveMessages([
        AiMessage(
          id: 'acp-u-live',
          role: AiRole.user,
          parts: const [AiTextPart(text: 'run')],
        ),
        AiMessage(
          id: 'acp-a-live',
          role: AiRole.assistant,
          parts: const [AiTextPart(text: 'Started')],
        ),
      ]);
      runtime.historyUpdates = const [
        AcpMessageChunk(role: AcpRole.user, content: 'run', isThought: false),
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'Started',
          isThought: false,
        ),
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: '\n\nDone',
          isThought: false,
        ),
      ];

      final cubit = bootCubit(transcript: transcript);
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      await pumpEventQueue();

      expect(runtime.loadHistoryCalls, 1);
      expect(cubit.state.messages, hasLength(2));
      expect(_textOf(cubit.state.messages.last), 'Started\n\nDone');
      expect(cubit.state.messages.last.id, 'acp-a-live');
      await cubit.close();
    },
  );

  test(
    'a prompt sent during history sync queues until the sync finishes',
    () async {
      final gate = Completer<void>();
      runtime.loadHistoryGate = gate;

      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );

      // The initial reconcile is blocked on the gate; the prompt must not race
      // the replay buffer's collection window at the session level.
      expect(runtime.loadHistoryCalls, 1);
      expect(cubit.sendPrompt('run the suite'), isTrue);
      await pumpEventQueue();
      expect(runtime.prompts, isEmpty);
      expect(cubit.state.inTurn, isTrue);
      expect(cubit.state.messages.last.role, AiRole.user);

      gate.complete();
      await pumpEventQueue();

      expect(runtime.prompts, ['run the suite']);
      await cubit.close();
    },
  );

  /// Arms the watch for a live turn that opens background task [toolCallId].
  Future<void> sendBackgroundTurn(
    AcpChatRuntimeCubit cubit, {
    String toolCallId = 'bg-1',
  }) async {
    cubit.sendPrompt('run');
    await pumpEventQueue();
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'Started',
        isThought: false,
      ),
    );
    runtime.emit(
      AcpToolCallUpdate(
        toolCallId: toolCallId,
        title: 'run_tests',
        status: AcpToolCallStatus.pending,
        background: true,
      ),
    );
    await pumpEventQueue();
    runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
    await pumpEventQueue();
  }

  test(
    'cursor background task stays running until the subagent finishes',
    () async {
      final leases = _RecordingSeatLeases();
      final cubit = bootCubit(
        seatLeases: leases,
      );
      await cubit.start(
        executable: 'cursor-agent',
        sessionToolDir: '/tmp/cursor',
        workingDirectory: '/w',
      );
      await pumpEventQueue();

      cubit.sendPrompt('run a background subtask');
      await pumpEventQueue();
      runtime.emit(
        const AcpMessageChunk(
          role: AcpRole.assistant,
          content: '已在后台启动子任务',
          isThought: false,
        ),
      );
      runtime.emit(
        const AcpToolCallUpdate(
          toolCallId: 'call-task-bg',
          title: 'Task: Background client peek',
          status: AcpToolCallStatus.completed,
          args: {'description': 'Background client peek'},
          result: {'durationMs': 270, 'isBackground': true},
          background: true,
        ),
      );
      runtime.emit(
        const AcpSubagentUpdate(
          subagentSessionId: 'b178',
          spawned: true,
          task: 'Background client peek',
        ),
      );
      await pumpEventQueue();
      runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
      await pumpEventQueue();

      expect(leases.acquires, isNotEmpty);
      expect(leases.acquires.last.label, 'Background client peek');
      expect(leases.releases, isEmpty);

      runtime.emit(
        const AcpSubagentUpdate(subagentSessionId: 'b178', state: 'completed'),
      );
      await pumpEventQueue();

      expect(leases.releases, hasLength(1));
      expect(
        leases.releases.single.leaseId,
        AcpChatRuntimeCubit.backgroundLeaseId,
      );
      await cubit.close();
    },
  );

  test(
    'a subagent that finishes before end_turn does not leave the session busy',
    () async {
      final leases = _RecordingSeatLeases();
      final cubit = bootCubit(
        seatLeases: leases,
      );
      await cubit.start(
        executable: 'cursor-agent',
        sessionToolDir: '/tmp/cursor',
        workingDirectory: '/w',
      );
      await pumpEventQueue();

      cubit.sendPrompt('run a background subtask');
      await pumpEventQueue();
      runtime.emit(
        const AcpToolCallUpdate(
          toolCallId: 'call-task-bg',
          title: 'Task: Background client peek',
          status: AcpToolCallStatus.completed,
          background: true,
        ),
      );
      runtime.emit(
        const AcpSubagentUpdate(
          subagentSessionId: 'b178',
          spawned: true,
          task: 'Background client peek',
        ),
      );
      runtime.emit(
        const AcpSubagentUpdate(subagentSessionId: 'b178', state: 'completed'),
      );
      await pumpEventQueue();
      runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
      await pumpEventQueue();

      expect(leases.acquires, isEmpty);
      expect(leases.releases, isEmpty);
      await cubit.close();
    },
  );

  test(
    'subagent spawn binds its session to an earlier tool card and persists it',
    () async {
      final fs = InMemoryFilesystem();
      final transcript = AcpChatTranscriptWriter(
        fs: fs,
        path: '/tp/acp-transcript.jsonl',
      );
      final cubit = bootCubit(transcript: transcript);
      await cubit.start(
        executable: 'cursor-agent',
        sessionToolDir: '/tmp/cursor',
        workingDirectory: '/w',
      );
      await pumpEventQueue();

      runtime.emit(
        const AcpSubagentUpdate(
          subagentSessionId: 'child-1',
          spawned: true,
          toolCallId: 'task-1',
          task: 'Inspect the repo',
        ),
      );
      runtime.emit(
        const AcpToolCallUpdate(
          toolCallId: 'task-1',
          title: 'Task: Inspect the repo',
          status: AcpToolCallStatus.completed,
          args: {'description': 'Inspect the repo'},
          result: {'isBackground': true},
          background: true,
        ),
      );
      await pumpEventQueue();

      final part = cubit.state.messages.last.parts.single as AiToolCallPart;
      expect(part.subagentSessionId, 'child-1');
      expect(part.category, AiToolCallCategory.subagent);

      runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
      await pumpEventQueue();
      final loaded = await transcript.loadMessages();
      final persisted = loaded.last.parts.single as AiToolCallPart;
      expect(persisted.subagentSessionId, 'child-1');
      expect(persisted.category, AiToolCallCategory.subagent);
      await cubit.close();
    },
  );

  test(
    'history replay restores subagent bindings without taking a lease',
    () async {
      runtime.historyUpdates = const [
        AcpToolCallUpdate(
          toolCallId: 'task-1',
          title: 'Task: Inspect the repo',
          status: AcpToolCallStatus.completed,
          result: {'isBackground': true},
          background: true,
        ),
        AcpSubagentUpdate(
          subagentSessionId: 'child-1',
          spawned: true,
          toolCallId: 'task-1',
        ),
      ];
      final leases = _RecordingSeatLeases();
      final cubit = bootCubit(seatLeases: leases);
      await cubit.start(
        executable: 'cursor-agent',
        sessionToolDir: '/tmp/cursor',
        workingDirectory: '/w',
      );

      bool bound() {
        final parts = cubit.state.messages.expand((message) => message.parts);
        return parts.whereType<AiToolCallPart>().any(
          (part) => part.subagentSessionId == 'child-1',
        );
      }

      final deadline = DateTime.now().add(const Duration(seconds: 2));
      while (!bound() && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await pumpEventQueue();
      }
      expect(bound(), isTrue);
      expect(leases.acquires, isEmpty);
      await cubit.close();
    },
  );

  test(
    'tool-call subagent_session_info binds the child session to its card',
    () async {
      final cubit = bootCubit();
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      await pumpEventQueue();

      cubit.sendPrompt('investigate the failure');
      await pumpEventQueue();
      runtime.emit(
        const AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'Spawning',
          isThought: false,
        ),
      );
      runtime.emit(
        const AcpToolCallUpdate(
          toolCallId: 'call-1',
          toolName: 'Task',
          title: 'Task',
          status: AcpToolCallStatus.inProgress,
          subagentSessionId: 'child-1',
        ),
      );
      await pumpEventQueue();

      AiToolCallPart? part;
      for (final message in cubit.state.messages) {
        for (final candidate in message.parts) {
          if (candidate is AiToolCallPart && candidate.toolCallId == 'call-1') {
            part = candidate;
          }
        }
      }
      expect(part, isNotNull);
      expect(part!.category, AiToolCallCategory.subagent);
      expect(part.subagentSessionId, 'child-1');

      // An RFD lifecycle frame carries no parentToolCallId; the binding above
      // is what lets the terminal state resolve back to this card.
      runtime.emit(
        const AcpSubagentUpdate(
          subagentSessionId: 'child-1',
          task: 'Investigate',
        ),
      );
      runtime.emit(
        const AcpSubagentUpdate(
          subagentSessionId: 'child-1',
          state: 'completed',
        ),
      );
      await pumpEventQueue();

      // A status-only patch carries no subagentSessionId and no tool identity;
      // the card must keep the binding recorded above rather than lose it.
      runtime.emit(
        const AcpToolCallUpdate(
          toolCallId: 'call-1',
          status: AcpToolCallStatus.completed,
        ),
      );
      await pumpEventQueue();

      final bound = cubit.state.messages
          .expand((message) => message.parts)
          .whereType<AiToolCallPart>()
          .singleWhere((candidate) => candidate.toolCallId == 'call-1');
      expect(bound.category, AiToolCallCategory.subagent);
      expect(bound.subagentSessionId, 'child-1');
      await cubit.close();
    },
  );

  /// Polls [condition] in real time (up to [timeout]) so the background-watch
  /// tests do not hinge on a fixed delay surviving full-suite load.
  Future<void> waitFor(
    bool Function() condition, {
    Duration timeout = const Duration(seconds: 10),
    String? reason,
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!condition()) {
      if (DateTime.now().isAfter(deadline)) {
        fail(reason ?? 'condition not met within $timeout');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await pumpEventQueue();
    }
  }

  test(
    'background watch tails the agent transcript instead of replaying history',
    () async {
      final source = _FakeBackgroundTranscript();
      final leases = _RecordingSeatLeases();
      String? boundToolDir;
      String? boundSessionId;
      final cubit = AcpChatRuntimeCubit(
        runtime: runtime,
        sessionId: 's1',
        tool: const AgentId('claude'),
        seatLeases: leases,
        backgroundTranscriptFactory:
            ({required String sessionToolDir, required String sessionId}) {
              boundToolDir = sessionToolDir;
              boundSessionId = sessionId;
              return source;
            },
        backgroundSyncWindow: const Duration(minutes: 1),
      )..ensureStrings(_testStrings);
      await cubit.start(
        executable: 'claude-agent-acp',
        sessionToolDir: '/tmp/claude',
        workingDirectory: '/w',
      );
      await pumpEventQueue();

      expect(boundToolDir, '/tmp/claude');
      expect(boundSessionId, 'acp-session-1');
      // The initial reconcile read the transcript, not the protocol.
      expect(runtime.loadHistoryCalls, 0);

      await sendBackgroundTurn(cubit);
      await cubit.syncHistory();
      await pumpEventQueue();

      expect(
        runtime.loadHistoryCalls,
        0,
        reason:
            'the watch must not replay history when the transcript is readable',
      );
      expect(source.refreshes, greaterThan(1));
      expect(leases.acquires, hasLength(1));
      await cubit.close();
    },
  );

  test('transcript progress releases the background lease', () async {
    final source = _FakeBackgroundTranscript();
    final leases = _RecordingSeatLeases();
    final cubit = AcpChatRuntimeCubit(
      runtime: runtime,
      sessionId: 's1',
      tool: const AgentId('claude'),
      seatLeases: leases,
      backgroundTranscriptFactory:
          ({required String sessionToolDir, required String sessionId}) =>
              source,
      backgroundSyncWindow: const Duration(minutes: 1),
    )..ensureStrings(_testStrings);
    await cubit.start(
      executable: 'claude-agent-acp',
      sessionToolDir: '/tmp/claude',
      workingDirectory: '/w',
    );
    await pumpEventQueue();

    await sendBackgroundTurn(cubit);
    await waitFor(() => leases.acquires.isNotEmpty);

    source.result = AcpBackgroundTranscriptResult(
      changed: true,
      messages: [
        AiMessage(
          id: 'claude-0',
          role: AiRole.user,
          parts: const [AiTextPart(text: 'run')],
        ),
        AiMessage(
          id: 'claude-1',
          role: AiRole.assistant,
          parts: const [AiTextPart(text: 'Started')],
        ),
        AiMessage(
          id: 'claude-2',
          role: AiRole.assistant,
          parts: const [AiTextPart(text: 'All tests passed')],
        ),
      ],
    );

    await cubit.syncHistory();
    await pumpEventQueue();
    expect(leases.releases, isNotEmpty);
    expect(_textOf(cubit.state.messages.last), contains('All tests passed'));
    await cubit.close();
  });

  test(
    'a reported out-of-turn run end releases the lease, not resumed output',
    () async {
      final leases = _RecordingSeatLeases();
      final cubit = AcpChatRuntimeCubit(
        runtime: runtime,
        sessionId: 's1',
        tool: const AgentId('claude'),
        seatLeases: leases,
        // The CLI reports the end of the run it drains for the finished
        // background task (CodeBuddy's `session_end`).
        holdsLeaseForOutOfTurnRun: true,
        backgroundSyncWindow: const Duration(minutes: 1),
      )..ensureStrings(_testStrings);
      await cubit.start(
        executable: 'claude-agent-acp',
        sessionToolDir: '/tmp/claude',
        workingDirectory: '/w',
      );
      await pumpEventQueue();

      await sendBackgroundTurn(cubit);
      await waitFor(() => leases.acquires.isNotEmpty);

      // The task finished and the agent resumed: its first output is the
      // *start* of a follow-up run, which can stay busy long after this text.
      runtime.emit(
        const AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'Task done, running the follow-up',
          isThought: false,
        ),
      );
      await waitFor(
        () => _textOf(cubit.state.messages.last).contains('follow-up'),
      );
      expect(
        cubit.state.inTurn,
        isTrue,
        reason: 'the resumed run is a turn in flight, not idle',
      );
      expect(
        leases.releases,
        isEmpty,
        reason: 'the resumed run is still in flight, not idle',
      );

      runtime.emit(const AcpOutOfTurnStop(kind: AcpStopKind.endTurn));
      await waitFor(() => leases.releases.isNotEmpty);
      expect(
        leases.releases.single.leaseId,
        AcpChatRuntimeCubit.backgroundLeaseId,
      );
      await waitFor(() => !cubit.state.inTurn);
      await cubit.close();
    },
  );

  test('live out-of-turn output starts a working turn', () async {
    final leases = _RecordingSeatLeases();
    final cubit = AcpChatRuntimeCubit(
      runtime: runtime,
      sessionId: 's1',
      tool: const AgentId('claude'),
      seatLeases: leases,
      holdsLeaseForOutOfTurnRun: true,
      backgroundSyncWindow: const Duration(minutes: 1),
    )..ensureStrings(_testStrings);
    await cubit.start(
      executable: 'claude-agent-acp',
      sessionToolDir: '/tmp/claude',
      workingDirectory: '/w',
    );
    await pumpEventQueue();

    await sendBackgroundTurn(cubit);
    await waitFor(() => leases.acquires.isNotEmpty);
    expect(cubit.state.inTurn, isFalse);

    // The CLI drained the task notification and is answering again: its
    // live output is a turn in flight even though we never sent a prompt.
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'Reading the output',
        isThought: false,
      ),
    );
    await waitFor(() => cubit.state.inTurn);
    expect(leases.releases, isEmpty);

    runtime.emit(const AcpOutOfTurnStop(kind: AcpStopKind.endTurn));
    await waitFor(() => leases.releases.isNotEmpty);
    await waitFor(() => !cubit.state.inTurn);
    await cubit.close();
  });

  test('an out-of-turn stop with no resumed output keeps the lease', () async {
    final source = _FakeBackgroundTranscript();
    final leases = _RecordingSeatLeases();
    final cubit = AcpChatRuntimeCubit(
      runtime: runtime,
      sessionId: 's1',
      tool: const AgentId('claude'),
      seatLeases: leases,
      backgroundTranscriptFactory:
          ({required String sessionToolDir, required String sessionId}) =>
              source,
      holdsLeaseForOutOfTurnRun: true,
      // No out-of-turn output arrived before the stop, so the watch cannot
      // have seen the follow-up run yet.
      backgroundSyncWindow: const Duration(minutes: 1),
    )..ensureStrings(_testStrings);
    await cubit.start(
      executable: 'claude-agent-acp',
      sessionToolDir: '/tmp/claude',
      workingDirectory: '/w',
    );
    await pumpEventQueue();

    await sendBackgroundTurn(cubit);
    await waitFor(() => leases.acquires.isNotEmpty);

    // The same frame ends a run the client cancelled; with no resumed
    // output behind it, the watch must keep holding the lease.
    runtime.emit(const AcpOutOfTurnStop(kind: AcpStopKind.cancelled));
    await pumpEventQueue();
    await pumpEventQueue();
    expect(leases.releases, isEmpty);
    expect(cubit.state.inTurn, isFalse);
    await cubit.close();
  });

  test(
    'on-disk liveness settles the lease at the watch window',
    () async {
      final probe = _FakeLivenessProbe(AcpBackgroundLiveness.idle);
      final leases = _RecordingSeatLeases();
      String? boundSessionId;
      final cubit = AcpChatRuntimeCubit(
        runtime: runtime,
        sessionId: 's1',
        tool: const AgentId('cursor'),
        seatLeases: leases,
        backgroundLivenessFactory:
            ({required String sessionToolDir, required String sessionId}) {
              boundSessionId = sessionId;
              return probe;
            },
        backgroundSyncWindow: const Duration(milliseconds: 100),
      )..ensureStrings(_testStrings);
      await cubit.start(
        executable: 'cursor-agent',
        sessionToolDir: '/tmp/cursor',
        workingDirectory: '/w',
      );
      await pumpEventQueue();

      await sendBackgroundTurn(cubit);
      await waitFor(() => leases.acquires.isNotEmpty);
      // The window edge runs one liveness check; an idle verdict settles it.
      await waitFor(() => probe.probes > 0);
      await waitFor(() => leases.releases.isNotEmpty);
      expect(
        leases.releases.single.leaseId,
        AcpChatRuntimeCubit.backgroundLeaseId,
      );
      expect(boundSessionId, runtime.sessionId);
      expect(probe.since, isNotNull);
      await cubit.close();
    },
  );

  test('an unknown liveness verdict still releases at the window', () async {
    final probe = _FakeLivenessProbe(AcpBackgroundLiveness.unknown);
    final leases = _RecordingSeatLeases();
    final cubit = AcpChatRuntimeCubit(
      runtime: runtime,
      sessionId: 's1',
      tool: const AgentId('cursor'),
      seatLeases: leases,
      backgroundLivenessFactory:
          ({required String sessionToolDir, required String sessionId}) =>
              probe,
      backgroundSyncWindow: const Duration(milliseconds: 100),
    )..ensureStrings(_testStrings);
    await cubit.start(
      executable: 'cursor-agent',
      sessionToolDir: '/tmp/cursor',
      workingDirectory: '/w',
    );
    await pumpEventQueue();

    await sendBackgroundTurn(cubit);
    await waitFor(() => probe.probes > 0);
    // No evidence either way: the window is the hard bound, so the lease is
    // released rather than held forever.
    await waitFor(() => leases.releases.isNotEmpty);
    await cubit.close();
  });

  test(
    'falls back to session/load when the transcript is not locatable',
    () async {
      final source = _FakeBackgroundTranscript()..result = null;
      final cubit = bootCubit(
        backgroundTranscriptFactory:
            ({required String sessionToolDir, required String sessionId}) =>
                source,
      );
      await cubit.start(
        executable: 'claude-agent-acp',
        sessionToolDir: '/tmp/claude',
        workingDirectory: '/w',
      );
      await pumpEventQueue();

      expect(source.refreshes, greaterThan(0));
      expect(runtime.loadHistoryCalls, 1);
      await cubit.close();
    },
  );

  test(
    'background watch holds the seat lease then releases it on completion',
    () async {
      final leases = _RecordingSeatLeases();
      final cubit = AcpChatRuntimeCubit(
        runtime: runtime,
        sessionId: 's1',
        tool: const AgentId('gemini'),
        seatLeases: leases,
        backgroundSyncWindow: const Duration(minutes: 1),
      )..ensureStrings(_testStrings);
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      await pumpEventQueue();

      const started = <AcpSessionUpdate>[
        AcpMessageChunk(role: AcpRole.user, content: 'run', isThought: false),
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'Started',
          isThought: false,
        ),
        AcpToolCallUpdate(
          toolCallId: 'bg-1',
          title: 'run_tests',
          status: AcpToolCallStatus.pending,
          background: true,
        ),
      ];
      runtime.historyUpdates = started;

      await sendBackgroundTurn(cubit);
      // The seat lease is what makes the surfaces show "background work
      // running" instead of `done` for the whole silent wait.
      await waitFor(() => leases.acquires.isNotEmpty);
      expect(leases.acquires, hasLength(1));
      expect(leases.acquires.single.memberId, 'acp');
      expect(
        leases.acquires.single.leaseId,
        AcpChatRuntimeCubit.backgroundLeaseId,
      );
      // The lease carries the tool title so the sidebar tooltip can say what
      // is still running instead of only "background work running".
      expect(leases.acquires.single.label, 'run_tests');
      expect(leases.releases, isEmpty);

      // No history is requested while the watch is live.
      final callsBefore = runtime.loadHistoryCalls;
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await pumpEventQueue();
      expect(runtime.loadHistoryCalls, callsBefore);
      expect(leases.releases, isEmpty);

      // The first reconcile only establishes the arm baseline (the launch
      // ack) — the still-running replay must not look like a completion.
      await cubit.syncHistory();
      expect(leases.releases, isEmpty);

      // The shell finished: the replay now carries the out-of-turn summary.
      runtime.historyUpdates = const [
        ...started,
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: '\n\nAll done',
          isThought: false,
        ),
      ];
      await cubit.syncHistory();
      await pumpEventQueue();

      expect(leases.releases, hasLength(1));
      expect(
        leases.releases.single.leaseId,
        AcpChatRuntimeCubit.backgroundLeaseId,
      );
      expect(_textOf(cubit.state.messages.last), contains('All done'));
      await cubit.close();
    },
  );

  test(
    'background watch survives a replay that launches another task',
    () async {
      final leases = _RecordingSeatLeases();
      final cubit = AcpChatRuntimeCubit(
        runtime: runtime,
        sessionId: 's1',
        tool: const AgentId('gemini'),
        seatLeases: leases,
        backgroundSyncWindow: const Duration(minutes: 1),
      )..ensureStrings(_testStrings);
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
      await pumpEventQueue();

      const first = <AcpSessionUpdate>[
        AcpMessageChunk(role: AcpRole.user, content: 'run', isThought: false),
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'Started',
          isThought: false,
        ),
        AcpToolCallUpdate(
          toolCallId: 'bg-1',
          title: 'run_tests',
          status: AcpToolCallStatus.pending,
          background: true,
        ),
      ];
      runtime.historyUpdates = first;
      await sendBackgroundTurn(cubit);
      await waitFor(() => leases.acquires.isNotEmpty);
      expect(leases.acquires, hasLength(1));

      // First reconcile establishes the arm baseline.
      await cubit.syncHistory();

      // First task done, but the agent immediately launches a second one.
      runtime.historyUpdates = const [
        ...first,
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: '\n\nfirst pass done',
          isThought: false,
        ),
        AcpToolCallUpdate(
          toolCallId: 'bg-2',
          title: 'run_tests',
          status: AcpToolCallStatus.pending,
          background: true,
        ),
      ];
      await cubit.syncHistory();
      expect(
        leases.releases,
        isEmpty,
        reason: 'a new background tool call keeps the watch alive',
      );

      // Second task done, no further launch.
      runtime.historyUpdates = const [
        ...first,
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: '\n\nfirst pass done',
          isThought: false,
        ),
        AcpToolCallUpdate(
          toolCallId: 'bg-2',
          title: 'run_tests',
          status: AcpToolCallStatus.pending,
          background: true,
        ),
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: '\n\nsecond pass done',
          isThought: false,
        ),
      ];
      await cubit.syncHistory();
      await pumpEventQueue();
      expect(leases.releases, hasLength(1));
      await cubit.close();
    },
  );

  test('closing the session releases a live background lease', () async {
    final leases = _RecordingSeatLeases();
    final cubit = AcpChatRuntimeCubit(
      runtime: runtime,
      sessionId: 's1',
      tool: const AgentId('gemini'),
      seatLeases: leases,
      backgroundSyncWindow: const Duration(minutes: 1),
    )..ensureStrings(_testStrings);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    await pumpEventQueue();
    runtime.historyUpdates = const [
      AcpMessageChunk(role: AcpRole.user, content: 'run', isThought: false),
      AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'Started',
        isThought: false,
      ),
      AcpToolCallUpdate(
        toolCallId: 'bg-1',
        title: 'run_tests',
        status: AcpToolCallStatus.pending,
        background: true,
      ),
    ];
    await sendBackgroundTurn(cubit);
    await waitFor(() => leases.acquires.isNotEmpty);
    expect(leases.acquires, hasLength(1));

    await cubit.close();
    expect(leases.releases, hasLength(1));
  });

  test('a foreground turn holds no background lease', () async {
    final leases = _RecordingSeatLeases();
    final cubit = bootCubit(seatLeases: leases);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    await pumpEventQueue();

    cubit.sendPrompt('hi');
    await pumpEventQueue();
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'hello',
        isThought: false,
      ),
    );
    await pumpEventQueue();
    runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
    await pumpEventQueue();

    expect(leases.acquires, isEmpty);
    await cubit.close();
  });

  test('a fast background task releases the lease on the first reconcile', () async {
    final leases = _RecordingSeatLeases();
    final cubit = AcpChatRuntimeCubit(
      runtime: runtime,
      sessionId: 's1',
      tool: const AgentId('gemini'),
      seatLeases: leases,
      backgroundSyncWindow: const Duration(minutes: 1),
    )..ensureStrings(_testStrings);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    await pumpEventQueue();

    // The task is already finished by the time the watch reconciles.
    runtime.historyUpdates = const [
      AcpMessageChunk(role: AcpRole.user, content: 'run', isThought: false),
      AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'Started',
        isThought: false,
      ),
      AcpToolCallUpdate(
        toolCallId: 'bg-1',
        title: 'run_tests',
        status: AcpToolCallStatus.pending,
        background: true,
      ),
      AcpMessageChunk(
        role: AcpRole.assistant,
        content: '\n\nquick result',
        isThought: false,
      ),
    ];
    await sendBackgroundTurn(cubit);
    await waitFor(() => leases.acquires.isNotEmpty);
    expect(leases.acquires, hasLength(1));
    expect(
      leases.releases,
      isEmpty,
      reason: 'arming the watch requests nothing and releases nothing',
    );

    await cubit.syncHistory();
    await pumpEventQueue();
    expect(leases.releases, hasLength(1));
    expect(_textOf(cubit.state.messages.last), contains('quick result'));
    await cubit.close();
  });

  test('a follow-up turn does not end a live background watch', () async {
    final leases = _RecordingSeatLeases();
    final cubit = AcpChatRuntimeCubit(
      runtime: runtime,
      sessionId: 's1',
      tool: const AgentId('gemini'),
      seatLeases: leases,
      backgroundSyncWindow: const Duration(minutes: 1),
    )..ensureStrings(_testStrings);
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );
    await pumpEventQueue();

    const started = <AcpSessionUpdate>[
      AcpMessageChunk(role: AcpRole.user, content: 'run', isThought: false),
      AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'Started',
        isThought: false,
      ),
      AcpToolCallUpdate(
        toolCallId: 'bg-1',
        title: 'run_tests',
        status: AcpToolCallStatus.pending,
        background: true,
      ),
    ];
    runtime.historyUpdates = started;
    await sendBackgroundTurn(cubit);
    await waitFor(() => leases.acquires.isNotEmpty);
    expect(leases.acquires, hasLength(1));

    // One reconcile that shows only the launch: nothing new, so the watch stays.
    await cubit.syncHistory();
    await pumpEventQueue();
    expect(leases.releases, isEmpty);

    // A second (foreground) turn arrives while the shell is still running.
    runtime.historyUpdates = const [
      ...started,
      AcpMessageChunk(role: AcpRole.user, content: 'status?', isThought: false),
      AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'still working',
        isThought: false,
      ),
    ];
    cubit.sendPrompt('status?');
    await pumpEventQueue();
    runtime.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'still working',
        isThought: false,
      ),
    );
    await pumpEventQueue();
    runtime.emit(const AcpStop(kind: AcpStopKind.endTurn));
    await pumpEventQueue();

    // The follow-up turn's own text must not read as the shell finishing.
    await cubit.syncHistory();
    await pumpEventQueue();
    expect(
      leases.releases,
      isEmpty,
      reason: 'the follow-up turn must not release the background lease',
    );

    // The shell finally finishes.
    runtime.historyUpdates = const [
      ...started,
      AcpMessageChunk(role: AcpRole.user, content: 'status?', isThought: false),
      AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'still working',
        isThought: false,
      ),
      AcpMessageChunk(
        role: AcpRole.assistant,
        content: '\n\nshell done',
        isThought: false,
      ),
    ];
    await cubit.syncHistory();
    await pumpEventQueue();
    expect(leases.releases, hasLength(1));
    expect(_textOf(cubit.state.messages.last), contains('shell done'));
    await cubit.close();
  });

  test('agentPid delegates to a process-backed runtime capability', () async {
    final pidCubit = AcpChatRuntimeCubit(
      runtime: _PidAcpRuntime(4242),
      sessionId: 's1',
      tool: const AgentId('gemini'),
    );

    expect(pidCubit.agentPid, 4242);

    await pidCubit.close();
  });

  test('agentPid is null when the runtime has no pid capability', () {
    final cubit = AcpChatRuntimeCubit(
      runtime: runtime,
      sessionId: 's1',
      tool: const AgentId('gemini'),
    );

    expect(cubit.agentPid, isNull);
  });

  test('available command updates replace the compose command list', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    runtime.emit(
      const AcpAvailableCommandsUpdate([
        AcpAvailableCommand(
          name: 'create_plan',
          description: 'Create a plan',
          inputHint: '<what>',
        ),
        AcpAvailableCommand(name: 'compact', description: ''),
      ]),
    );
    await pumpEventQueue();

    expect(cubit.state.availableCommands.map((command) => command.name), [
      'create_plan',
      'compact',
    ]);
    final first = cubit.state.availableCommands.first;
    expect(first.descriptionText, 'Create a plan');
    expect(first.argumentHint, '<what>');
    expect(cubit.state.availableCommands.last.descriptionText, isNull);
    await cubit.close();
  });

  test('an empty available command update keeps the previous list', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    runtime.emit(
      const AcpAvailableCommandsUpdate([
        AcpAvailableCommand(name: 'deploy', description: 'Deploy'),
      ]),
    );
    await pumpEventQueue();
    runtime.emit(const AcpAvailableCommandsUpdate([]));
    await pumpEventQueue();

    expect(cubit.state.availableCommands.single.name, 'deploy');
    await cubit.close();
  });

  test('handshake-time available commands seed the compose list', () async {
    runtime.availableCommands = const [
      AcpAvailableCommand(name: 'deploy', description: 'Deploy the app'),
    ];
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/tmp/tool',
      workingDirectory: '/w',
    );

    expect(cubit.state.availableCommands.single.name, 'deploy');
    expect(
      cubit.state.availableCommands.single.descriptionText,
      'Deploy the app',
    );
    await cubit.close();
  });

  test('auth_required recovers once when a fresh lease is available', () async {
    var recoveryCalls = 0;
    runtime.startError = acpd.RpcError(
      code: acpd.ErrorCode.authRequired.code,
      message: 'auth required',
    );
    final cubit = bootCubit(
      authRecovery: (sessionId) async {
        recoveryCalls++;
        // The recovery re-runs start(); clear the injected error so the
        // retry succeeds.
        runtime.startError = null;
        return true;
      },
    );

    await cubit.start(
      executable: 'grok',
      sessionToolDir: '/tmp/grok',
      workingDirectory: '/workspace',
    );

    expect(recoveryCalls, 1);
    expect(runtime.started, isTrue);
    // The retried connection must run the same success wiring as a first
    // attempt: launching would mean no subscriptions and no ready phase.
    expect(cubit.state.phase, AcpChatPhase.ready);
    expect(cubit.state.error, isNull);
    // ...and be usable: the prompt actually reaches the runtime.
    expect(cubit.sendPrompt('hi'), isTrue);
    await pumpEventQueue();
    expect(runtime.prompts, ['hi']);
    await cubit.close();
  });

  test('auth_required recovery is attempted exactly once', () async {
    var recoveryCalls = 0;
    runtime.startError = acpd.RpcError(
      code: acpd.ErrorCode.authRequired.code,
      message: 'auth required',
    );
    final cubit = bootCubit(
      authRecovery: (sessionId) async {
        recoveryCalls++;
        // Leave the error injected: the retry fails the same way, which must
        // end the session instead of looping back into another recovery.
        return true;
      },
    );

    await cubit.start(
      executable: 'grok',
      sessionToolDir: '/tmp/grok',
      workingDirectory: '/workspace',
    );

    expect(recoveryCalls, 1);
    expect(cubit.state.phase, AcpChatPhase.ended);
    expect(cubit.state.error?.kind, AcpChatErrorKind.authRequired);
    expect(cubit.state.error?.message, 'Not logged in');
    await cubit.close();
  });

  test('auth_required recovery that throws ends the session', () async {
    runtime.startError = acpd.RpcError(
      code: acpd.ErrorCode.authRequired.code,
      message: 'auth required',
    );
    final cubit = bootCubit(
      authRecovery: (sessionId) async => throw StateError('boom'),
    );

    // Must not propagate: start() always ends the session itself.
    await cubit.start(
      executable: 'grok',
      sessionToolDir: '/tmp/grok',
      workingDirectory: '/workspace',
    );

    expect(cubit.state.phase, AcpChatPhase.ended);
    expect(cubit.state.error?.kind, AcpChatErrorKind.authRequired);
    await cubit.close();
  });

  test(
    'auth_required retry that cannot launch ends with launchFailed',
    () async {
      runtime.startError = acpd.RpcError(
        code: acpd.ErrorCode.authRequired.code,
        message: 'auth required',
      );
      final cubit = bootCubit(
        authRecovery: (sessionId) async {
          // Lease renewed, but the retried process fails to launch: the user
          // does not need to sign in, so this is not a login problem.
          runtime.startError = StateError('ProcessException: not found');
          return true;
        },
      );

      await cubit.start(
        executable: 'grok',
        sessionToolDir: '/tmp/grok',
        workingDirectory: '/workspace',
      );

      expect(cubit.state.phase, AcpChatPhase.ended);
      expect(cubit.state.error?.kind, AcpChatErrorKind.launchFailed);
      expect(cubit.state.error?.message, 'Failed to start the agent');
      await cubit.close();
    },
  );

  test('auth_required ends with authRequired when login is needed', () async {
    runtime.startError = acpd.RpcError(
      code: acpd.ErrorCode.authRequired.code,
      message: 'auth required',
    );
    final cubit = bootCubit(authRecovery: (sessionId) async => false);

    await cubit.start(
      executable: 'grok',
      sessionToolDir: '/tmp/grok',
      workingDirectory: '/workspace',
    );

    expect(cubit.state.phase, AcpChatPhase.ended);
    expect(cubit.state.error?.kind, AcpChatErrorKind.authRequired);
    await cubit.close();
  });

  test('auth_required recovery that hangs times out and needs login', () {
    fakeAsync((async) {
      runtime.startError = acpd.RpcError(
        code: acpd.ErrorCode.authRequired.code,
        message: 'auth required',
      );
      // A hung IdP must not leave the seat stuck in launching forever.
      final cubit = bootCubit(
        authRecovery: (sessionId) => Completer<bool>().future,
      );
      unawaited(
        cubit.start(
          executable: 'grok',
          sessionToolDir: '/tmp/grok',
          workingDirectory: '/workspace',
        ),
      );
      async.flushMicrotasks();
      expect(cubit.state.phase, isNot(AcpChatPhase.ended));

      // The 20s recovery timeout fires and ends the session cleanly.
      async.elapse(const Duration(seconds: 21));
      async.flushMicrotasks();

      expect(cubit.state.phase, AcpChatPhase.ended);
      expect(cubit.state.error?.kind, AcpChatErrorKind.authRequired);
      unawaited(cubit.close());
      async.flushMicrotasks();
    });
  });

  test('reloadSession keeps the restored branch transcript ids', () async {
    final fs = InMemoryFilesystem();
    final transcript = AcpChatTranscriptWriter(fs: fs, path: '/tp/acp.jsonl');
    final switchable = _SwitchableAcpRuntime()
      ..reloadUpdates = const [
        AcpMessageChunk(
          role: AcpRole.user,
          content: 'parent prompt',
          isThought: false,
        ),
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'parent answer',
          isThought: false,
        ),
      ];
    runtime = switchable;
    final cubit = bootCubit(transcript: transcript);
    await cubit.start(
      executable: 'codebuddy',
      sessionToolDir: '/tmp/codebuddy',
      workingDirectory: '/repo',
    );
    // The rewind restored this branch's snapshot before asking for the switch.
    await transcript.saveMessages(const [
      AiMessage(
        id: 'acp-u-persisted',
        role: AiRole.user,
        parts: [AiTextPart(text: 'parent prompt')],
      ),
      AiMessage(
        id: 'acp-a-persisted',
        role: AiRole.assistant,
        parts: [AiTextPart(text: 'parent answer')],
      ),
    ]);

    expect(await cubit.reloadSession('agent-parent'), isTrue);

    expect(cubit.state.messages.map((m) => m.id), [
      'acp-u-persisted',
      'acp-a-persisted',
    ]);

    // The agent session is append-only and may carry turns from another
    // branch; a history replay must not inject them after a switch.
    switchable.historyUpdates = const [
      AcpMessageChunk(
        role: AcpRole.user,
        content: 'other branch prompt',
        isThought: false,
      ),
    ];
    await cubit.syncHistory();
    expect(cubit.state.messages.map(_textOf), [
      'parent prompt',
      'parent answer',
    ]);
    await cubit.close();
  });

  test('reloadSession replaces the transcript with the replay', () async {
    final switchable = _SwitchableAcpRuntime()
      ..reloadUpdates = const [
        AcpMessageChunk(
          role: AcpRole.user,
          content: 'parent prompt',
          isThought: false,
        ),
        AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'parent answer',
          isThought: false,
        ),
      ];
    runtime = switchable;
    final cubit = bootCubit();
    await cubit.start(
      executable: 'codebuddy',
      sessionToolDir: '/tmp/codebuddy',
      workingDirectory: '/repo',
    );
    // Live output from the branch being switched away from.
    switchable.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'other branch',
        isThought: false,
      ),
    );
    await pumpEventQueue();
    expect(cubit.state.messages, hasLength(1));

    expect(await cubit.reloadSession('agent-parent'), isTrue);

    expect(switchable.reloadedTo, 'agent-parent');
    expect(switchable.sessionId, 'agent-parent');
    // The previous branch's row must not survive the switch.
    expect(cubit.state.messages.map(_textOf), [
      'parent prompt',
      'parent answer',
    ]);
    await cubit.close();
  });

  test('reloadSession works from the idle phase after a turn', () async {
    // An edit always arrives with the previous turn already finished, so the
    // cubit sits in `idle`, never in `ready`. The fast path must accept it.
    final switchable = _SwitchableAcpRuntime()
      ..reloadUpdates = const [
        AcpMessageChunk(
          role: AcpRole.user,
          content: 'parent prompt',
          isThought: false,
        ),
      ];
    runtime = switchable;
    final cubit = bootCubit();
    await cubit.start(
      executable: 'codebuddy',
      sessionToolDir: '/tmp/codebuddy',
      workingDirectory: '/repo',
    );
    switchable.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'old answer',
        isThought: false,
      ),
    );
    switchable.emit(const AcpStop(kind: AcpStopKind.endTurn));
    await pumpEventQueue();
    expect(cubit.state.phase, AcpChatPhase.idle);

    expect(cubit.reloadSessionBlocker, isNull);
    expect(await cubit.reloadSession('agent-parent'), isTrue);
    expect(cubit.state.messages.map(_textOf), ['parent prompt']);
    await cubit.close();
  });

  test('reloadSession keeps the transcript when the switch fails', () async {
    final switchable = _SwitchableAcpRuntime()
      ..reloadError = StateError('switch rejected');
    runtime = switchable;
    final cubit = bootCubit();
    await cubit.start(
      executable: 'codebuddy',
      sessionToolDir: '/tmp/codebuddy',
      workingDirectory: '/repo',
    );
    switchable.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'still here',
        isThought: false,
      ),
    );
    await pumpEventQueue();

    expect(await cubit.reloadSession('agent-parent'), isFalse);

    expect(cubit.state.messages.map(_textOf), ['still here']);
    await cubit.close();
  });

  test('reloadSession declines when the runtime cannot switch', () async {
    final cubit = bootCubit();
    await cubit.start(
      executable: 'gemini',
      sessionToolDir: '/t',
      workingDirectory: '/repo',
    );

    expect(cubit.reloadSessionBlocker, 'runtime-cannot-reload');
    expect(await cubit.reloadSession('agent-2'), isFalse);
    await cubit.close();
  });

  test('reloadSession declines when the agent retires its session', () async {
    // A duplicate `session/load` retires the session on some agents (qoder),
    // so the capability must be checked before the work tree is restored.
    final switchable = _SwitchableAcpRuntime()..reloadSupported = false;
    runtime = switchable;
    final cubit = bootCubit();
    await cubit.start(
      executable: 'qoder',
      sessionToolDir: '/tmp/qoder',
      workingDirectory: '/repo',
    );
    switchable.emit(
      const AcpMessageChunk(
        role: AcpRole.assistant,
        content: 'kept',
        isThought: false,
      ),
    );
    await pumpEventQueue();

    expect(cubit.canReloadSession, isFalse);
    expect(cubit.reloadSessionBlocker, 'agent-cannot-reload');
    expect(await cubit.reloadSession('agent-parent'), isFalse);
    expect(switchable.reloadedTo, isNull);
    expect(cubit.state.messages.map(_textOf), ['kept']);
    await cubit.close();
  });
}

/// Throws on [readString] for [throwPath] so hydrate fails without touching disk.
class _ThrowingReadFilesystem extends InMemoryFilesystem {
  _ThrowingReadFilesystem({required this.throwPath});

  final String throwPath;

  @override
  Future<String?> readString(String path) async {
    if (path == throwPath) {
      throw StateError('simulated transcript read failure');
    }
    return super.readString(path);
  }
}

/// Gates [saveMessages] so tests can observe checkpoint-after-persist order.
class _GatedSaveTranscript extends AcpChatTranscriptWriter {
  _GatedSaveTranscript({
    required super.fs,
    required super.path,
    required this.gateForSave,
    required this.onSave,
  });

  final Completer<void>? Function(int saveCount) gateForSave;
  final void Function(int saveCount) onSave;
  int _saves = 0;

  @override
  Future<void> saveMessages(List<AiMessage> messages) async {
    _saves++;
    onSave(_saves);
    final gate = gateForSave(_saves);
    if (gate != null) await gate.future;
    return super.saveMessages(messages);
  }
}

/// Delays [readString] of [delayPath] until [gate] completes; all other
/// [InMemoryFilesystem] methods delegate immediately so seed writes succeed.
class _DelayedReadFilesystem extends InMemoryFilesystem {
  _DelayedReadFilesystem({required this.delayPath, required this.gate});

  final String delayPath;
  final Completer<void> gate;

  @override
  Future<String?> readString(String path) async {
    if (path == delayPath) await gate.future;
    return super.readString(path);
  }
}

List<String> _messageShape(List<AiMessage> messages) {
  return [
    for (final message in messages)
      '${message.role.name}:${[for (final part in message.parts) switch (part) {
          AiTextPart(:final text) => 'text:$text',
          AiReasoningPart(:final text) => 'think:$text',
          AiToolCallPart(:final toolCallId, :final toolName, :final status) => 'tool:$toolCallId:$toolName:${status.name}',
          AiCompactionPart(:final compactionId, :final status) => 'compact:$compactionId:${status.name}',
        }].join('|')}',
  ];
}

String _textOf(AiMessage message) => [
  for (final part in message.parts)
    if (part is AiTextPart) part.text,
].join();

/// Tombstone records written to an append-only transcript, i.e. the persists
/// that told the next replay a previously recorded message must disappear.
Future<List<Map<String, Object?>>> _dropRecords(
  InMemoryFilesystem fs,
  String path,
) async {
  final raw = await fs.readString(path);
  if (raw == null || raw.trim().isEmpty) return const [];
  return [
    for (final line in const LineSplitter().convert(raw))
      if (line.trim().isNotEmpty)
        if (jsonDecode(line) case final Map<String, Object?> record
            when record['type'] == 'drop')
          record,
  ];
}
