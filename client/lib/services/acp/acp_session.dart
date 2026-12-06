import 'package:acpd/acpd.dart' as acpd;
import 'package:collection/collection.dart';

part 'acp_mode_state.dart';
part 'acp_tool_kind.dart';
part 'acp_config_option.dart';

/// The sender of a streamed message chunk.
enum AcpRole { assistant, user }

/// Why a prompt turn ended.
enum AcpStopKind {
  /// The agent finished its reply normally.
  endTurn,

  /// The agent stopped before finishing (refused or aborted mid-turn).
  aborted,

  /// The turn ended because a token or turn budget was exhausted.
  maxTokens,

  /// The user cancelled the turn.
  cancelled,

  /// The turn failed because the agent requires authentication.
  authRequired,

  /// The turn failed with a surfaced (translated) error.
  error,
}

/// Lifecycle status of a tool call.
enum AcpToolCallStatus { pending, inProgress, completed, failed }

/// Relative importance of a plan entry.
enum AcpPlanEntryPriority { high, medium, low }

/// Lifecycle state of a plan entry.
enum AcpPlanEntryStatus { pending, inProgress, completed }

/// One entry in an agent-reported execution plan.
class AcpPlanEntry {
  const AcpPlanEntry({
    required this.content,
    required this.priority,
    required this.status,
  });

  final String content;
  final AcpPlanEntryPriority priority;
  final AcpPlanEntryStatus status;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpPlanEntry &&
          content == other.content &&
          priority == other.priority &&
          status == other.status;

  @override
  int get hashCode => Object.hash(content, priority, status);
}

/// A turn event mapped from ACP `session/update` notifications.
///
/// `base` (not `sealed`) so Cursor extension updates in
/// [acp_client_extensions] can subclass without living in this file.
base class AcpSessionUpdate {
  const AcpSessionUpdate();
}

/// A streamed chunk of a user/assistant message.
final class AcpMessageChunk extends AcpSessionUpdate {
  const AcpMessageChunk({
    required this.role,
    required this.content,
    required this.isThought,
  });

  final AcpRole role;

  /// The text payload (non-text content blocks are skipped).
  final String content;

  /// Whether this is the agent's internal reasoning rather than its reply.
  final bool isThought;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpMessageChunk &&
          role == other.role &&
          content == other.content &&
          isThought == other.isThought;

  @override
  int get hashCode => Object.hash(role, content, isThought);
}

/// Lifecycle of a context-window compaction reported by the agent.
enum AcpCompactionStatus { inProgress, completed, failed, cancelled, other }

/// A compaction boundary or a patch to one.
///
/// [status], [summary] and [error] are patches: null means "unchanged".
/// [summaryAppend] streams a chunk of retained summary text.
final class AcpCompactionUpdate extends AcpSessionUpdate {
  const AcpCompactionUpdate({
    required this.compactionId,
    this.status,
    this.summary,
    this.summaryAppend,
    this.error,
  });

  final String compactionId;
  final AcpCompactionStatus? status;
  final String? summary;
  final String? summaryAppend;
  final String? error;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpCompactionUpdate &&
          compactionId == other.compactionId &&
          status == other.status &&
          summary == other.summary &&
          summaryAppend == other.summaryAppend &&
          error == other.error;

  @override
  int get hashCode =>
      Object.hash(compactionId, status, summary, summaryAppend, error);
}

/// One file replacement reported by an ACP tool call.
final class AcpToolDiff {
  const AcpToolDiff({required this.path, required this.newText, this.oldText});

  final String path;
  final String newText;
  final String? oldText;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpToolDiff &&
          path == other.path &&
          newText == other.newText &&
          oldText == other.oldText;

  @override
  int get hashCode => Object.hash(path, newText, oldText);
}

/// A tool call initiation or status/content update.
final class AcpToolCallUpdate extends AcpSessionUpdate {
  const AcpToolCallUpdate({
    required this.toolCallId,
    this.toolName,
    this.title,
    this.status,
    this.args,
    this.result,
    this.background = false,
    this.subagentSessionId,
    this.kind,
    this.locations = const [],
    this.diffs = const [],
  });

  final String toolCallId;

  /// ACP tool identity (`execute`, `read`, or a native name such as `Bash`).
  ///
  /// Distinct from [title], which is the human label and is often the shell
  /// command itself. Null on a status-only patch.
  final String? toolName;

  /// The tool call's title when the agent reported one.
  final String? title;

  /// The reported status (omitted fields keep the previous status).
  final AcpToolCallStatus? status;

  /// The agent's `rawInput` object, when it reported one. Task-shaped tools
  /// (`TaskCreate` / `TaskUpdate` / `TodoWrite`) keep their payload here, and
  /// the task board reads the same keys PTY transcripts use.
  final Map<String, Object?>? args;

  /// The agent's `rawOutput` (or its display text), when it reported one.
  /// `TaskCreate` returns "Task #N created successfully: …" here, which is how
  /// later `TaskUpdate` calls find the task they belong to.
  final Object? result;

  /// Whether the agent launched this shell/tool call in the background.
  ///
  /// ACP v1 has no out-of-turn update stream, so background work started here
  /// can outlive the prompt turn without any further `session/update` frames.
  /// The chat layer uses this flag to start history reconciliation.
  final bool background;

  /// Child ACP session bound to this tool card by the subagents RFD
  /// (`_meta.subagent_session_info`). Null until the agent reports it.
  final String? subagentSessionId;

  /// Semantic class reported by the agent. Null on patches that omit it.
  final AcpToolKind? kind;

  /// Files the call touched, in wire order. Empty when the agent reported
  /// none (the chat keeps what the card already shows).
  final List<AcpToolLocation> locations;

  /// File replacements in wire order; empty on status-only patches.
  final List<AcpToolDiff> diffs;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpToolCallUpdate &&
          toolCallId == other.toolCallId &&
          toolName == other.toolName &&
          title == other.title &&
          status == other.status &&
          background == other.background &&
          subagentSessionId == other.subagentSessionId &&
          kind == other.kind &&
          _sameLocations(locations, other.locations) &&
          _sameDiffs(diffs, other.diffs) &&
          const DeepCollectionEquality().equals(result, other.result) &&
          const DeepCollectionEquality().equals(args, other.args);

  @override
  int get hashCode => Object.hash(
    toolCallId,
    toolName,
    title,
    status,
    background,
    subagentSessionId,
    kind,
    Object.hashAll(locations),
    Object.hashAll(diffs),
    result == null ? null : const DeepCollectionEquality().hash(result),
    args == null ? null : DeepCollectionEquality().hash(args),
  );

  static bool _sameLocations(List<AcpToolLocation> a, List<AcpToolLocation> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _sameDiffs(List<AcpToolDiff> a, List<AcpToolDiff> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// The agent's execution plan (each update replaces the previous plan).
final class AcpPlan extends AcpSessionUpdate {
  const AcpPlan({required this.entries});

  final List<AcpPlanEntry> entries;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpPlan && _sameEntries(entries, other.entries);

  @override
  int get hashCode => Object.hashAll(entries);

  static bool _sameEntries(List<AcpPlanEntry> a, List<AcpPlanEntry> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// A context-usage sample reported by the agent (`usage_update`).
///
/// ACP exposes the context window as `used` / `size`. Probe 1.4.3
/// (Antigravity) shows `used` is a per-turn context delta, not a cumulative
/// total and not output tokens; the chat layer persists the raw sample and
/// derives nothing from it.
final class AcpUsageUpdate extends AcpSessionUpdate {
  const AcpUsageUpdate({this.used, this.size, this.cost});

  /// Maps an acpd `usage_update` onto the chat-layer variant.
  factory AcpUsageUpdate.fromAcpd(acpd.UsageSessionUpdate update) =>
      AcpUsageUpdate(used: update.used, size: update.size, cost: update.cost);

  final int? used;
  final int? size;
  final acpd.Cost? cost;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpUsageUpdate &&
          used == other.used &&
          size == other.size &&
          cost == other.cost;

  @override
  int get hashCode => Object.hash(used, size, cost);
}

/// The terminal event of a prompt turn.
final class AcpStop extends AcpSessionUpdate {
  const AcpStop({required this.kind, this.message});

  final AcpStopKind kind;

  /// Error or auth-required display text. Consumers must use [kind], not this
  /// text, to determine the failure semantics.
  final String? message;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpStop && kind == other.kind && message == other.message;

  @override
  int get hashCode => Object.hash(kind, message);
}

/// The end of a run the agent started on its own — typically the follow-up
/// turn it drains for a finished background task. There is no
/// `session/prompt` request open for it, so it cannot arrive as [AcpStop];
/// CLIs that report it do so with a private notification (CodeBuddy's
/// `session_end`). It only tells the out-of-turn watch that the resumed run
/// is over.
final class AcpOutOfTurnStop extends AcpSessionUpdate {
  const AcpOutOfTurnStop({required this.kind});

  final AcpStopKind kind;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is AcpOutOfTurnStop && kind == other.kind;

  @override
  int get hashCode => kind.hashCode;
}

/// Auth status from the agent (`_auth/status_update` or an unknown
/// `session/update` with the same payload). Reporting-only: `kind: none`
/// is a CLI probe, not a confirmed logout, so the chat cubit does not
/// insert a system row from it.
final class AcpAuthNotice extends AcpSessionUpdate {
  const AcpAuthNotice({required this.loggedIn, this.message});

  final bool loggedIn;
  final String? message;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpAuthNotice &&
          loggedIn == other.loggedIn &&
          message == other.message;

  @override
  int get hashCode => Object.hash(loggedIn, message);
}

/// One model the agent advertises for the open session.
///
/// ACP exposes model selection as a `session/set_config_option` entry whose
/// category is `model`; [id] is the wire value, [name] is the agent's label.
class AcpModelOption {
  const AcpModelOption({
    required this.id,
    required this.name,
    this.description,
    this.creditMultiplier,
  });

  final String id;
  final String name;
  final String? description;

  /// Account credit multiplier for the model, split out of the description
  /// text when the agent reports it (`x0.29 credits`).
  final String? creditMultiplier;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpModelOption &&
          id == other.id &&
          name == other.name &&
          description == other.description &&
          creditMultiplier == other.creditMultiplier;

  @override
  int get hashCode => Object.hash(id, name, description, creditMultiplier);
}

/// The agent-advertised model selector for the open ACP session.
///
/// Null when the agent does not negotiate a `model` config option (many
/// agents still only accept the launch-time provider/model configuration).
class AcpModelState {
  const AcpModelState({
    required this.configId,
    required this.currentId,
    required this.options,
  });

  /// Config option id used by `session/set_config_option`.
  final String configId;

  /// Currently selected option value.
  final String currentId;

  /// Selectable models, in the agent's order.
  final List<AcpModelOption> options;

  AcpModelOption? get currentOption {
    for (final option in options) {
      if (option.id == currentId) return option;
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpModelState &&
          configId == other.configId &&
          currentId == other.currentId &&
          _sameOptions(options, other.options);

  @override
  int get hashCode => Object.hash(configId, currentId, Object.hashAll(options));

  static bool _sameOptions(List<AcpModelOption> a, List<AcpModelOption> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// The agent changed its config options (including the model selector).
final class AcpModelStateUpdate extends AcpSessionUpdate {
  const AcpModelStateUpdate({required this.state});

  /// The new model state, or null when the agent no longer advertises one.
  final AcpModelState? state;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpModelStateUpdate && state == other.state;

  @override
  int get hashCode => state?.hashCode ?? 0;
}

/// One command the agent advertised through `available_commands_update`.
final class AcpAvailableCommand {
  const AcpAvailableCommand({
    required this.name,
    required this.description,
    this.inputHint,
  });

  final String name;
  final String description;
  final String? inputHint;
}

/// The agent replaced its advertised command list (non-empty only).
final class AcpAvailableCommandsUpdate extends AcpSessionUpdate {
  const AcpAvailableCommandsUpdate(this.commands);

  final List<AcpAvailableCommand> commands;
}

/// ACP child-agent lifecycle in the private dialect (`subagent_spawned` /
/// `subagent_state_update`).
///
/// A background Task returns immediately (`rawOutput.isBackground`), and the
/// parent turn ends while the child keeps running. These frames are the only
/// signal that the child is still alive and, later, that it finished — so the
/// session list can stay on the running indicator and then leave it.
final class AcpSubagentUpdate extends AcpSessionUpdate {
  const AcpSubagentUpdate({
    required this.subagentSessionId,
    this.spawned = false,
    this.name,
    this.task,
    this.state,
    this.toolCallId,
  });

  final String subagentSessionId;

  /// True for `subagent_spawned`. A state update leaves this false.
  final bool spawned;

  final String? name;
  final String? task;

  /// `completed` / `failed` / `cancelled` / `disconnected`, or null while the
  /// child is still running.
  final String? state;

  final String? toolCallId;

  bool get terminal => switch (state) {
    'completed' || 'failed' || 'cancelled' || 'disconnected' => true,
    _ => false,
  };

  /// Parses a Cursor subagent session update, or null when [json] is a
  /// different `sessionUpdate` or is missing `subagentSessionId`.
  static AcpSubagentUpdate? tryParse(Map<String, Object?> json) {
    final kind = json['sessionUpdate'];
    if (kind != 'subagent_spawned' && kind != 'subagent_state_update') {
      return null;
    }
    final id = _nonEmptyString(json['subagentSessionId']);
    if (id == null) return null;
    final toolCallId =
        _nonEmptyString(json['parentToolCallId']) ??
        _nonEmptyString(json['toolCallId']) ??
        _metaToolCallId(json);
    final spawned = kind == 'subagent_spawned';
    return AcpSubagentUpdate(
      subagentSessionId: id,
      spawned: spawned,
      name: _nonEmptyString(json['name']),
      task: _nonEmptyString(json['task']),
      state: spawned ? null : _nonEmptyString(json['state']),
      toolCallId: toolCallId,
    );
  }
}

String? _metaToolCallId(Map<String, Object?> json) {
  final meta = json['_meta'];
  if (meta is! Map) return null;
  for (final namespace in ['cursor', 'qoder', 'teampilot']) {
    final value = meta[namespace];
    if (value is Map) {
      final id = _nonEmptyString(value['toolCallId']);
      if (id != null) return id;
    }
  }
  return null;
}

String? _nonEmptyString(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// Parses structured ACP auth notices from a JSON-RPC params map.
///
/// Wire shapes observed:
/// - method `_auth/status_update` with `{authStatus: {kind, label}}`
///   (`kind` is `none` / `account` / `api_key` / `gateway` / `external`)
/// - method `_auth/status_update` with `{kind, message}`
/// - `session/update` whose inner `sessionUpdate` is `_auth/status_update`
AcpAuthNotice? parseAcpAuthNotice(
  Map<String, Object?> params, {
  String? method,
}) {
  final nested = params['update'];
  final map = nested is Map ? Map<String, Object?>.from(nested) : params;
  final sessionUpdate = map['sessionUpdate'] as String? ?? method ?? '';
  final statusRaw = map['authStatus'] ?? map['status'];
  final status = statusRaw is Map ? Map<String, Object?>.from(statusRaw) : map;
  final kind = (status['kind'] as String? ?? map['kind'] as String? ?? '')
      .toLowerCase();
  final message =
      (status['label'] as String? ??
              status['message'] as String? ??
              map['label'] as String? ??
              map['message'] as String?)
          ?.trim();
  final looksAuth =
      method == '_auth/status_update' ||
      sessionUpdate == '_auth/status_update' ||
      map.containsKey('authStatus');
  if (!looksAuth) return null;
  const loggedInKinds = {
    'account',
    'api_key',
    'gateway',
    'external',
    'logged_in',
    'authenticated',
    'ok',
  };
  return AcpAuthNotice(
    loggedIn: loggedInKinds.contains(kind),
    message: (message == null || message.isEmpty) ? null : message,
  );
}
