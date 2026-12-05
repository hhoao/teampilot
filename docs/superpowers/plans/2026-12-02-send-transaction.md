# Send Transaction Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make a send become a first-class per-session transaction created on the tap frame, so Chat renders the user bubble and "starting" status from the first build, with one durable source for delivery, retry, and restart recovery.

**Architecture:** A `SendTransaction` lives in the session pod's `SendState`; a `SendPipeline` drives create→worktree→connect→deliver→landed through ports; a write-ahead journal persists it; UI reads a single resolver. Parallel state (`pendingLandingPrompts`, `FailedMessageStore`, `worktreeLaunches`, widget mailbox queue, `pendingUserText`/`suppressEmptyPane`) is deleted.

**Tech Stack:** Flutter, bloc `ChatCubit` + `SessionPod`, `ai_message_core`, `equatable`, `InMemoryFilesystem` test harness, slang i18n, `dart run tool/run_tests.dart`.

## Global Constraints

- Never run `flutter test`. Run tests with `cd client && dart run tool/run_tests.dart <paths>`; use `flutter analyze` for the inner loop.
- One commit per task. Message format: `feat(send): ...` / `refactor(send): ...` / `test(send): ...`.
- New service files live under `client/lib/services/chat/send/`; ports live in that feature. No `pages/` imports from `services/`.
- User-facing copy goes through slang: edit `client/lib/i18n/session_en.i18n.json` and `session_zh.i18n.json`, then `cd client && dart run tool/generate_l10n.dart`. Never hand-edit `translations*.g.dart`.
- Diagnostics use `AppLogger`; no `print`. User errors use `context.l10n`.
- Tests use `client/test/support/in_memory_filesystem.dart`; no real disk or subprocess.
- A transaction id is the `clientTurnId`: the optimistic bubble id and the durable dedupe key.
- Status copy reuses `session.historyStarting` (`启动中…`/`Starting…`), `session.historyRunning`, `session.remoteProvisionPreparing`.
- Do not keep backward compatibility with `pendingLandingPrompts`, `FailedMessageStore`, `worktreeLaunches`, or `pendingUserText`.

---

## File Structure

New:

| File | Responsibility |
| --- | --- |
| `client/lib/services/chat/send/send_intent.dart` | Immutable send input and enums |
| `client/lib/services/chat/send/send_transaction.dart` | Transaction, phases, worktree step, failure |
| `client/lib/services/chat/send/send_state.dart` | Immutable transaction list and queries |
| `client/lib/services/chat/send/send_transaction_store.dart` | Legal transitions, id reuse, persistence calls |
| `client/lib/services/chat/send/send_journal.dart` | Atomic per-session journal |
| `client/lib/services/chat/send/send_ports.dart` | `SendSessionPort`, `SendChannel`, `SendTranscriptPort`, `SendPorts`, `SendProgressSink` |
| `client/lib/services/chat/send/send_pipeline.dart` | Orchestration and cancellation |
| `client/lib/services/chat/send/send_channels.dart` | ACP / PTY / mailbox channel adapters |
| `client/lib/services/chat/send/send_status_resolver.dart` | One live-status projection |
| `client/lib/pages/home_workspace/workspace/landing_send_session_port.dart` | `SendSessionPort` over the existing landing create/connect/worktree flow |

Modified: `SessionPod`/`SessionPodState`, `ChatCubit`, `workspace_session_actions.dart`, `workspace_chat_pane.dart`, `session_chat_view.dart`, `session_chat_message_area.dart`, `session_history_review_messages.dart`, `session_history_thread.dart`, `session_chat_compose_section.dart`, `follow_up_queue_drainer.dart`, `automation_*`, l10n.

Removed: `chat_cubit_pending_landing_prompt_test.dart`, `failed_message_store.dart`, `failed_message_record.dart`, `history_mailbox_queued_strip.dart` state ownership, `worktree_launches` state.

---

### Task 1: Pure send model

**Files:**
- Create: `client/lib/services/chat/send/send_intent.dart`
- Create: `client/lib/services/chat/send/send_transaction.dart`
- Create: `client/lib/services/chat/send/send_state.dart`
- Test: `client/test/services/chat/send/send_transaction_test.dart`

**Interfaces:**
- Consumes: `SessionPurpose` (`client/lib/models/app_session.dart`), `AutoWorktreePlan` (`client/lib/services/git/auto_worktree_plan.dart`).
- Produces: `SendIntent`, `SendOrigin`, `SendChannelKind`, `SendAttachment`, `SendTransaction`, `SendPhase`, `SendWorktreePhase`, `SendWorktreeStep`, `SendFailure`, `SendFailureCode`, `SendState`.

- [ ] **Step 1: Write the failing test**

Create `client/test/services/chat/send/send_transaction_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_state.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';

SendTransaction _tx(
  String id, {
  SendPhase phase = SendPhase.submitted,
  DateTime? createdAt,
}) => SendTransaction(
  id: id,
  intent: SendIntent(
    workspaceId: 'ws',
    sessionId: 's1',
    memberId: 'team-lead',
    text: 'hello',
    origin: SendOrigin.landing,
  ),
  channel: SendChannelKind.acp,
  phase: phase,
  createdAt: createdAt ?? DateTime.utc(2026, 12, 2, 8),
  updatedAt: createdAt ?? DateTime.utc(2026, 12, 2, 8),
);

void main() {
  test('round-trips through JSON including attachments and worktree', () {
    final tx = _tx('a').copyWith(
      phase: SendPhase.accepted,
      channel: SendChannelKind.pty,
      attachments: const [
        SendAttachment(path: '/tmp/a.png', name: 'a.png', mime: 'image/png'),
      ],
      worktree: const SendWorktreeStep(
        phase: SendWorktreePhase.created,
        log: 'HEAD is now at abc',
      ),
      mailId: 'mail-1',
    );

    final restored = SendTransaction.fromJson(tx.toJson())!;
    expect(restored, tx);
  });

  test('rejects unknown phase strings instead of guessing', () {
    final json = _tx('a').toJson()..['phase'] = 'teleported';
    expect(SendTransaction.fromJson(json), isNull);
  });

  test('head is the last visible transaction and skips landed/cancelled', () {
    final state = SendState(
      transactions: [
        _tx('a', phase: SendPhase.landed),
        _tx('b', phase: SendPhase.accepted),
        _tx('c', phase: SendPhase.cancelled),
        _tx('d', phase: SendPhase.failed),
        _tx('e', phase: SendPhase.launching),
      ],
    );
    expect(state.head?.id, 'e');
    expect(state.visible.map((t) => t.id), ['b', 'd', 'e']);
    expect(state.byId('b')?.phase, SendPhase.accepted);
  });

  test('transaction with no attachment defaults to an empty list', () {
    expect(_tx('a').attachments, isEmpty);
    expect(_tx('a').worktree.phase, SendWorktreePhase.none);
  });
}
```

- [ ] **Step 2: Run the test and confirm it fails**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/send/send_transaction_test.dart`

Expected: compilation failure, `SendIntent`/`SendTransaction` not found.

- [ ] **Step 3: Write `send_intent.dart`**

```dart
import 'package:equatable/equatable.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/services/git/auto_worktree_plan.dart';

enum SendOrigin { landing, history, selection, automation, edit }

enum SendChannelKind { acp, pty, mailbox }

class SendAttachment extends Equatable {
  const SendAttachment({
    required this.path,
    required this.name,
    required this.mime,
  });

  final String path;
  final String name;
  final String mime;

  Map<String, Object?> toJson() => {'path': path, 'name': name, 'mime': mime};

  static SendAttachment? fromJson(Map<String, Object?> json) {
    final path = json['path'] as String?;
    final name = json['name'] as String?;
    final mime = json['mime'] as String?;
    if (path == null || path.isEmpty || name == null || mime == null) {
      return null;
    }
    return SendAttachment(path: path, name: name, mime: mime);
  }

  @override
  List<Object?> get props => [path, name, mime];
}

class SendIntent extends Equatable {
  const SendIntent({
    required this.workspaceId,
    required this.sessionId,
    required this.memberId,
    required this.text,
    required this.origin,
    this.attachments = const [],
    this.channelHint,
    this.workingDirectory = '',
    this.autoWorktree,
    this.purpose = SessionPurpose.normal,
    this.workflowId = '',
    this.replacesMessageId,
  });

  final String workspaceId;
  final String sessionId;
  final String memberId;
  final String text;
  final List<SendAttachment> attachments;
  final SendOrigin origin;
  final SendChannelKind? channelHint;
  final String workingDirectory;
  final AutoWorktreePlan? autoWorktree;
  final SessionPurpose purpose;
  final String workflowId;
  final String? replacesMessageId;

  @override
  List<Object?> get props => [
    workspaceId,
    sessionId,
    memberId,
    text,
    attachments,
    origin,
    channelHint,
    workingDirectory,
    autoWorktree,
    purpose,
    workflowId,
    replacesMessageId,
  ];
}
```

- [ ] **Step 4: Write `send_transaction.dart`**

```dart
import 'package:equatable/equatable.dart';
import 'package:teampilot/services/git/auto_worktree_plan.dart';

import 'send_intent.dart';

enum SendPhase {
  submitted,
  launching,
  delivering,
  accepted,
  landed,
  failed,
  cancelled;

  bool get isVisible =>
      this != SendPhase.landed && this != SendPhase.cancelled;
}

enum SendWorktreePhase { none, creating, created, failed }

enum SendFailureCode {
  journalWrite,
  sessionOpen,
  worktree,
  connect,
  delivery,
  interrupted,
}

class SendFailure extends Equatable {
  const SendFailure({required this.code, this.raw});

  final SendFailureCode code;
  final String? raw;

  String get messageKey => 'session.sendFailure.${code.name}';

  Map<String, Object?> toJson() => {
    'code': code.name,
    if (raw != null && raw!.isNotEmpty) 'raw': raw,
  };

  static SendFailure? fromJson(Map<String, Object?> json) {
    final rawCode = json['code'] as String?;
    if (rawCode == null) return null;
    final code = SendFailureCode.values
        .where((value) => value.name == rawCode)
        .firstOrNull;
    if (code == null) return null;
    return SendFailure(code: code, raw: json['raw'] as String?);
  }

  @override
  List<Object?> get props => [code, raw];
}

class SendWorktreeStep extends Equatable {
  const SendWorktreeStep({this.phase = SendWorktreePhase.none, this.log = ''});

  final SendWorktreePhase phase;
  final String log;

  Map<String, Object?> toJson() => {'phase': phase.name, 'log': log};

  static SendWorktreeStep fromJson(Map<String, Object?> json) {
    final raw = json['phase'] as String?;
    final phase = SendWorktreePhase.values
        .where((value) => value.name == raw)
        .firstOrNull;
    return SendWorktreeStep(
      phase: phase ?? SendWorktreePhase.none,
      log: json['log'] as String? ?? '',
    );
  }

  @override
  List<Object?> get props => [phase, log];
}

class SendTransaction extends Equatable {
  const SendTransaction({
    required this.id,
    required this.intent,
    required this.channel,
    required this.phase,
    required this.createdAt,
    required this.updatedAt,
    this.worktree = const SendWorktreeStep(),
    this.failure,
    this.mailId,
  });

  final String id;
  final SendIntent intent;
  final SendChannelKind channel;
  final SendPhase phase;
  final SendWorktreeStep worktree;
  final DateTime createdAt;
  final DateTime updatedAt;
  final SendFailure? failure;
  final String? mailId;

  SendTransaction copyWith({
    SendPhase? phase,
    SendChannelKind? channel,
    SendWorktreeStep? worktree,
    DateTime? updatedAt,
    SendFailure? failure,
    bool clearFailure = false,
    String? mailId,
    bool clearMailId = false,
  }) => SendTransaction(
    id: id,
    intent: intent,
    channel: channel ?? this.channel,
    phase: phase ?? this.phase,
    worktree: worktree ?? this.worktree,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    failure: clearFailure ? null : (failure ?? this.failure),
    mailId: clearMailId ? null : (mailId ?? this.mailId),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'text': intent.text,
    'attachments': [for (final a in intent.attachments) a.toJson()],
    'origin': intent.origin.name,
    'channel': channel.name,
    'phase': phase.name,
    'memberId': intent.memberId,
    'workspaceId': intent.workspaceId,
    'sessionId': intent.sessionId,
    'workingDirectory': intent.workingDirectory,
    'purpose': intent.purpose.value,
    'workflowId': intent.workflowId,
    if (intent.replacesMessageId != null)
      'replacesMessageId': intent.replacesMessageId,
    if (intent.autoWorktree != null)
      'autoWorktree': {
        'mainRepoPath': intent.autoWorktree!.mainRepoPath,
        'baseOid': intent.autoWorktree!.baseOid,
        'branch': intent.autoWorktree!.branch,
        'worktreePath': intent.autoWorktree!.worktreePath,
      },
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'worktree': worktree.toJson(),
    if (failure != null) 'failure': failure!.toJson(),
    if (mailId != null && mailId!.isNotEmpty) 'mailId': mailId,
  };

  static SendTransaction? fromJson(Map<String, Object?> json) {
    final id = json['id'] as String?;
    final text = json['text'] as String?;
    final createdAt = DateTime.tryParse(json['createdAt'] as String? ?? '');
    final updatedAt = DateTime.tryParse(json['updatedAt'] as String? ?? '');
    final origin = SendOrigin.values
        .where((value) => value.name == json['origin'])
        .firstOrNull;
    final channel = SendChannelKind.values
        .where((value) => value.name == json['channel'])
        .firstOrNull;
    final phase = SendPhase.values
        .where((value) => value.name == json['phase'])
        .firstOrNull;
    if (id == null ||
        text == null ||
        createdAt == null ||
        updatedAt == null ||
        origin == null ||
        channel == null ||
        phase == null) {
      return null;
    }
    final attachments = <SendAttachment>[
      for (final entry in (json['attachments'] as List? ?? const []))
        if (entry is Map)
          if (SendAttachment.fromJson(entry.cast<String, Object?>())
              case final attachment?)
            attachment,
    ];
    final worktree = json['worktree'];
    final failure = json['failure'];
    return SendTransaction(
      id: id,
      intent: SendIntent(
        workspaceId: json['workspaceId'] as String? ?? '',
        sessionId: json['sessionId'] as String? ?? '',
        memberId: json['memberId'] as String? ?? '',
        text: text,
        attachments: attachments,
        origin: origin,
        workingDirectory: json['workingDirectory'] as String? ?? '',
        autoWorktree: _planFromJson(json['autoWorktree']),
        purpose: SessionPurpose.decode(json['purpose']),
        workflowId: json['workflowId'] as String? ?? '',
        replacesMessageId: json['replacesMessageId'] as String?,
      ),
      channel: channel,
      phase: phase,
      createdAt: createdAt.toUtc(),
      updatedAt: updatedAt.toUtc(),
      worktree: worktree is Map
          ? SendWorktreeStep.fromJson(worktree.cast<String, Object?>())
          : const SendWorktreeStep(),
      failure: failure is Map
          ? SendFailure.fromJson(failure.cast<String, Object?>())
          : null,
      mailId: json['mailId'] as String?,
    );
  }

  @override
  List<Object?> get props => [
    id,
    intent,
    channel,
    phase,
    worktree,
    createdAt,
    updatedAt,
    failure,
    mailId,
  ];
}

AutoWorktreePlan? _planFromJson(Object? raw) {
  if (raw is! Map) return null;
  final map = raw.cast<String, Object?>();
  final mainRepoPath = map['mainRepoPath'] as String?;
  final baseOid = map['baseOid'] as String?;
  final branch = map['branch'] as String?;
  final worktreePath = map['worktreePath'] as String?;
  if (mainRepoPath == null ||
      baseOid == null ||
      branch == null ||
      worktreePath == null) {
    return null;
  }
  return AutoWorktreePlan(
    mainRepoPath: mainRepoPath,
    baseOid: baseOid,
    branch: branch,
    worktreePath: worktreePath,
  );
}
```

- [ ] **Step 5: Write `send_state.dart`**

```dart
import 'package:equatable/equatable.dart';

import 'send_transaction.dart';

class SendState extends Equatable {
  const SendState({this.transactions = const []});

  final List<SendTransaction> transactions;

  bool get isEmpty => transactions.isEmpty;

  List<SendTransaction> get visible => [
    for (final tx in transactions)
      if (tx.phase.isVisible) tx,
  ];

  SendTransaction? get head {
    final rows = visible;
    return rows.isEmpty ? null : rows.last;
  }

  SendTransaction? byId(String id) {
    for (final tx in transactions) {
      if (tx.id == id) return tx;
    }
    return null;
  }

  SendState upsert(SendTransaction tx) {
    final next = List<SendTransaction>.of(transactions);
    final index = next.indexWhere((row) => row.id == tx.id);
    if (index < 0) {
      next.add(tx);
    } else {
      next[index] = tx;
    }
    return SendState(transactions: List.unmodifiable(next));
  }

  SendState remove(String id) => SendState(
    transactions: List.unmodifiable([
      for (final tx in transactions)
        if (tx.id != id) tx,
    ]),
  );

  SendState replaceAll(Iterable<SendTransaction> rows) =>
      SendState(transactions: List.unmodifiable(rows));

  @override
  List<Object?> get props => [transactions];
}
```

- [ ] **Step 6: Run the test**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/send/send_transaction_test.dart`

Expected: PASS.

- [ ] **Step 7: Commit**

```bash
git add client/lib/services/chat/send/send_intent.dart client/lib/services/chat/send/send_transaction.dart client/lib/services/chat/send/send_state.dart client/test/services/chat/send/send_transaction_test.dart
git commit -m "feat(send): add the send transaction model"
```

---

### Task 2: Per-session send journal

**Files:**
- Modify: `client/packages/teampilot-agent-api/lib/src/storage/workspace_layout.dart` (after `failedMessagesFile`, line 129)
- Create: `client/lib/services/chat/send/send_journal.dart`
- Test: `client/test/services/chat/send/send_journal_test.dart`

**Interfaces:**
- Consumes: Task 1 model; `Filesystem` (`client/lib/services/io/filesystem.dart`); `WorkspaceLayout`, `LockPool` from `package:teampilot_agent_api/teampilot_agent_api.dart`.
- Produces: `WorkspaceLayout.sendJournalFile(String workspaceId, String sessionId)`; `SendJournal({required Filesystem fs, required String rootPath, LockPool? locks})`, `Future<List<SendTransaction>> load(String workspaceId, String sessionId)`, `Future<void> save(String workspaceId, String sessionId, SendState state)`.

- [ ] **Step 1: Write the failing tests**

Create `client/test/services/chat/send/send_journal_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_journal.dart';
import 'package:teampilot/services/chat/send/send_state.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../../support/in_memory_filesystem.dart';

SendTransaction _tx(String id, {SendPhase phase = SendPhase.submitted}) =>
    SendTransaction(
      id: id,
      intent: SendIntent(
        workspaceId: 'ws',
        sessionId: 's1',
        memberId: 'team-lead',
        text: 'hello',
        origin: SendOrigin.landing,
      ),
      channel: SendChannelKind.acp,
      phase: phase,
      createdAt: DateTime.utc(2026, 12, 2, 8),
      updatedAt: DateTime.utc(2026, 12, 2, 8),
    );

void main() {
  late InMemoryFilesystem fs;
  late SendJournal journal;

  setUp(() {
    fs = InMemoryFilesystem();
    journal = SendJournal(fs: fs, rootPath: '/teampilot');
  });

  test('round-trips a state from a fresh journal instance', () async {
    final state = SendState(transactions: [_tx('a'), _tx('b')]);
    await journal.save('ws', 's1', state);

    final reloaded = SendJournal(fs: fs, rootPath: '/teampilot');
    expect(await reloaded.load('ws', 's1'), state.transactions);
  });

  test('save replaces a row with the same id instead of appending', () async {
    final first = _tx('a');
    await journal.save('ws', 's1', SendState(transactions: [first]));
    final accepted = first.copyWith(phase: SendPhase.accepted);
    await journal.save('ws', 's1', SendState(transactions: [accepted]));

    expect((await journal.load('ws', 's1')).single.phase, SendPhase.accepted);
  });

  test('missing or corrupt files load as empty', () async {
    expect(await journal.load('ws', 'missing'), isEmpty);
    final file = WorkspaceLayout(
      teampilotRoot: '/teampilot',
      fs: fs,
    ).sendJournalFile('ws', 's1');
    await fs.ensureDir(fs.pathContext.dirname(file));
    await fs.writeString(file, '{not json');
    expect(await journal.load('ws', 's1'), isEmpty);
  });

  test('sessions are isolated', () async {
    await journal.save('ws', 's1', SendState(transactions: [_tx('a')]));
    expect(await journal.load('ws', 's2'), isEmpty);
  });
}
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/send/send_journal_test.dart`

Expected: compilation failure, `SendJournal` not found.

- [ ] **Step 3: Add the layout path**

In `client/packages/teampilot-agent-api/lib/src/storage/workspace_layout.dart`, after `failedMessagesFile`:

```dart
  /// Session-owned write-ahead journal for user sends.
  String sendJournalFile(String workspaceId, String sessionId) =>
      _ctx.join(sessionDir(workspaceId, sessionId), 'send-journal.json');
```

- [ ] **Step 4: Write `send_journal.dart`**

```dart
import 'dart:convert';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../io/filesystem.dart';
import 'send_state.dart';
import 'send_transaction.dart';

/// Write-ahead journal for [SendTransaction]s, one file per session.
class SendJournal {
  SendJournal({
    required Filesystem fs,
    required String rootPath,
    LockPool? locks,
  }) : _fs = fs,
       _layout = WorkspaceLayout(teampilotRoot: rootPath, fs: fs),
       _locks = locks ?? LockPool();

  final Filesystem _fs;
  final WorkspaceLayout _layout;
  final LockPool _locks;

  Future<List<SendTransaction>> load(
    String workspaceId,
    String sessionId,
  ) async {
    try {
      final text = await _fs.readString(
        _layout.sendJournalFile(workspaceId, sessionId),
      );
      if (text == null || text.isEmpty) return const [];
      final root = (jsonDecode(text) as Map).cast<String, Object?>();
      final entries = root['transactions'];
      if (entries is! List) return const [];
      return [
        for (final entry in entries)
          if (entry is Map)
            if (SendTransaction.fromJson(entry.cast<String, Object?>())
                case final tx?)
              tx,
      ];
    } on Object {
      return const [];
    }
  }

  Future<void> save(
    String workspaceId,
    String sessionId,
    SendState state,
  ) => _locks.synchronized(_key(workspaceId, sessionId), () async {
    final file = _layout.sendJournalFile(workspaceId, sessionId);
    await _fs.ensureDir(_fs.pathContext.dirname(file));
    await _fs.atomicWrite(
      file,
      jsonEncode({
        'version': 1,
        'transactions': [for (final tx in state.transactions) tx.toJson()],
      }),
    );
  });

  String _key(String workspaceId, String sessionId) =>
      '${workspaceId.trim()}/${sessionId.trim()}';
}
```

- [ ] **Step 5: Run the tests**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/send/send_journal_test.dart`

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add client/packages/teampilot-agent-api/lib/src/storage/workspace_layout.dart client/lib/services/chat/send/send_journal.dart client/test/services/chat/send/send_journal_test.dart
git commit -m "feat(send): add the write-ahead send journal"
```

---

### Task 3: SessionPod owns send state and transitions

**Files:**
- Modify: `client/lib/cubits/session/session_pod.dart`
- Create: `client/lib/services/chat/send/send_transaction_store.dart`
- Modify: `client/lib/cubits/chat_cubit.dart` (`ensurePodRuntime` around line 833)
- Test: `client/test/services/chat/send/send_transaction_store_test.dart`
- Test: `client/test/cubits/chat_cubit_pod_registry_test.dart` (add one case)

**Interfaces:**
- Consumes: Task 1, Task 2.
- Produces:
  - `SessionPodState.sends` (`SendState`).
  - `SessionPod.sendStore` (`SendTransactionStore?`), `SessionPod.applySendState(SendState)`.
  - `SendTransactionStore({required SendJournal journal, required String workspaceId, required String sessionId, required String Function() newId, required void Function(SendState) onChanged, DateTime Function()? now})`.
  - `SendTransaction begin(SendIntent intent)`, `void transition(String id, SendPhase phase, {SendWorktreeStep? worktree, SendFailure? failure, String? mailId, bool clearFailure = false})`, `void upsert(SendTransaction tx)`, `void remove(String id)`, `Future<void> persist()`, `Future<void> restore()`.
  - `ChatCubit.ensurePodRuntime(String sessionId, {String? workspaceId})`.

- [ ] **Step 1: Write the failing store test**

Create `client/test/services/chat/send/send_transaction_store_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_journal.dart';
import 'package:teampilot/services/chat/send/send_state.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';
import 'package:teampilot/services/chat/send/send_transaction_store.dart';

import '../../../support/in_memory_filesystem.dart';

SendIntent _intent({String text = 'hello'}) => SendIntent(
  workspaceId: 'ws',
  sessionId: 's1',
  memberId: 'team-lead',
  text: text,
  origin: SendOrigin.landing,
);

void main() {
  late SendJournal journal;
  late SendState emitted;
  late SendTransactionStore store;
  var counter = 0;

  setUp(() {
    final fs = InMemoryFilesystem();
    journal = SendJournal(fs: fs, rootPath: '/teampilot');
    emitted = const SendState();
    counter = 0;
    store = SendTransactionStore(
      journal: journal,
      workspaceId: 'ws',
      sessionId: 's1',
      newId: () => 'id-${++counter}',
      now: () => DateTime.utc(2026, 12, 2, 8, 0, counter),
      onChanged: (state) => emitted = state,
    );
  });

  test('begin creates a submitted transaction with a stable client turn id', () {
    final tx = store.begin(_intent());
    expect(tx.id, 'id-1');
    expect(tx.phase, SendPhase.submitted);
    expect(tx.channel, SendChannelKind.acp);
    expect(store.state.byId(tx.id), tx);
    expect(emitted.byId(tx.id), tx);
  });

  test('transitions are legal-only and do not mutate on rejection', () {
    final tx = store.begin(_intent());
    store.transition(tx.id, SendPhase.launching);
    store.transition(tx.id, SendPhase.landed);
    expect(
      () => store.transition(tx.id, SendPhase.delivering),
      throwsA(isA<StateError>()),
    );
    expect(store.state.byId(tx.id)!.phase, SendPhase.landed);
  });

  test('retry reuses the same id and keeps the bubble position', () {
    final tx = store.begin(_intent());
    store.transition(tx.id, SendPhase.failed,
        failure: const SendFailure(code: SendFailureCode.connect));
    store.retry(tx.id);
    expect(store.state.transactions.single.id, tx.id);
    expect(store.state.transactions.single.phase, SendPhase.submitted);
    expect(store.state.transactions.single.failure, isNull);
  });

  test('persist and restore round-trip through the journal', () async {
    final first = store.begin(_intent(text: 'one'));
    store.transition(first.id, SendPhase.launching);
    await store.persist();

    final restored = SendTransactionStore(
      journal: journal,
      workspaceId: 'ws',
      sessionId: 's1',
      newId: () => 'never',
      onChanged: (_) {},
    );
    await restored.restore();
    expect(restored.state.transactions.single.id, first.id);
    expect(restored.state.transactions.single.phase, SendPhase.launching);
  });
}
```

- [ ] **Step 2: Run the test and confirm it fails**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/send/send_transaction_store_test.dart`

Expected: compilation failure, `SendTransactionStore` not found.

- [ ] **Step 3: Write `send_transaction_store.dart`**

```dart
import 'send_intent.dart';
import 'send_journal.dart';
import 'send_state.dart';
import 'send_transaction.dart';

class SendTransactionStore {
  SendTransactionStore({
    required SendJournal journal,
    required this.workspaceId,
    required this.sessionId,
    required String Function() newId,
    required void Function(SendState) onChanged,
    DateTime Function()? now,
  }) : _journal = journal,
       _newId = newId,
       _onChanged = onChanged,
       _now = now ?? (() => DateTime.now().toUtc());

  final SendJournal _journal;
  final String workspaceId;
  final String sessionId;
  final String Function() _newId;
  final void Function(SendState) _onChanged;
  final DateTime Function() _now;

  SendState _state = const SendState();
  SendState get state => _state;

  SendTransaction begin(SendIntent intent) {
    final now = _now();
    final tx = SendTransaction(
      id: _newId(),
      intent: intent,
      channel: intent.channelHint ?? SendChannelKind.acp,
      phase: SendPhase.submitted,
      createdAt: now,
      updatedAt: now,
    );
    _set(_state.upsert(tx));
    return tx;
  }

  void transition(
    String id,
    SendPhase phase, {
    SendWorktreeStep? worktree,
    SendFailure? failure,
    String? mailId,
    bool clearFailure = false,
  }) {
    final current = _state.byId(id);
    if (current == null) {
      throw StateError('SendTransaction $id does not exist');
    }
    if (!_canMove(current.phase, phase)) {
      throw StateError(
        'Illegal send transition ${current.phase.name} -> ${phase.name}',
      );
    }
    _set(
      _state.upsert(
        current.copyWith(
          phase: phase,
          worktree: worktree,
          failure: failure,
          clearFailure: clearFailure,
          mailId: mailId,
          updatedAt: _now(),
        ),
      ),
    );
  }

  void retry(String id) {
    final current = _state.byId(id);
    if (current == null || current.phase != SendPhase.failed) return;
    _set(
      _state.upsert(
        current.copyWith(
          phase: SendPhase.submitted,
          clearFailure: true,
          updatedAt: _now(),
        ),
      ),
    );
  }

  void upsert(SendTransaction tx) => _set(_state.upsert(tx));

  void remove(String id) => _set(_state.remove(id));

  Future<void> persist() => _journal.save(workspaceId, sessionId, _state);

  Future<void> restore() async {
    final rows = await _journal.load(workspaceId, sessionId);
    _set(SendState(transactions: List.unmodifiable(rows)));
  }

  void _set(SendState next) {
    if (identical(next, _state)) return;
    _state = next;
    _onChanged(next);
  }

  static bool _canMove(SendPhase from, SendPhase to) {
    if (from == to) return true;
    if (from == SendPhase.landed || from == SendPhase.cancelled) return false;
    return switch (from) {
      SendPhase.submitted => to == SendPhase.launching ||
          to == SendPhase.failed ||
          to == SendPhase.cancelled,
      SendPhase.launching => to == SendPhase.delivering ||
          to == SendPhase.failed ||
          to == SendPhase.cancelled,
      SendPhase.delivering => to == SendPhase.accepted ||
          to == SendPhase.landed ||
          to == SendPhase.failed ||
          to == SendPhase.cancelled,
      SendPhase.accepted => to == SendPhase.landed || to == SendPhase.failed,
      SendPhase.failed => to == SendPhase.submitted,
      SendPhase.landed || SendPhase.cancelled => false,
    };
  }
}
```

- [ ] **Step 4: Add send state to the pod**

In `client/lib/cubits/session/session_pod.dart`:

```dart
import '../../services/chat/send/send_journal.dart';
import '../../services/chat/send/send_state.dart';
import '../../services/chat/send/send_transaction_store.dart';
```

Add to `SessionPodState` constructor/fields:

```dart
    this.sends = const SendState(),
```
```dart
  final SendState sends;
```
Add to `copyWith`:

```dart
    SendState? sends,
```
```dart
    final nextSends = sends ?? this.sends;
```
Include `nextSends != this.sends` in `changed`, pass `sends: nextSends`, and add `sends` to the props of equality? `SessionPodState` equality is `sessionId + revision`, so just bump revision. Include `sends` in the `SessionPodState(...)` constructors and `withRevisionBumped`.

In `SessionPod`:

```dart
  SessionPod({
    required this.sessionId,
    required this.workspaceId,
    this.history,
    SendJournal? journal,
    String Function()? newSendId,
  }) : _state = initial ??
           SessionPodState(sessionId: sessionId, workspaceId: workspaceId);

  static final _uuid = Uuid();

  late final SendTransactionStore? sendStore = journal == null
      ? null
      : SendTransactionStore(
          journal: journal,
          workspaceId: workspaceId,
          sessionId: sessionId,
          newId: newSendId ?? _uuid.v4,
          onChanged: applySendState,
        );

  void applySendState(SendState sends) {
    if (_state.sends == sends) return;
    _state = _state.copyWith(sends: sends);
    if (!_inBatch) notifyListeners();
  }
```

Add `import 'package:uuid/uuid.dart';` (already used in the codebase). Keep the existing constructor's `initial` parameter.

- [ ] **Step 5: Wire the journal in `ensurePodRuntime`**

In `client/lib/cubits/chat_cubit.dart`:

Apply this diff; leave the existing `history:` argument byte-for-byte unchanged:

```diff
-  SessionPod ensurePodRuntime(String sessionId) {
+  SessionPod ensurePodRuntime(String sessionId, {String? workspaceId}) {
     final sid = sessionId.trim();
     final existing = _pods[sid];
     if (existing != null) return existing;
     final tab = _tabStore.getOpenTabBySessionId(sid);
     final loader = historyLoader;
     final pod = SessionPod(
       sessionId: sid,
-      workspaceId: tab?.workspaceId ?? '',
+      workspaceId: workspaceId ?? tab?.workspaceId ?? '',
       history: /* unchanged */,
+      journal: SendJournal(
+        fs: _storage.fs,
+        rootPath: _storage.appDataRoot,
+        locks: _storage.locks.pool('send-journal'),
+      ),
     );
     _pods[sid] = pod;
     _podRegistry.bump();
     return pod;
   }
```

Do not replace the `history:` block; only the two marked lines change and the `journal:` argument is added.

Add `import '../services/chat/send/send_journal.dart';` and keep the existing `HistoryStore` construction unchanged.

- [ ] **Step 6: Add the pod-registry case**

In `client/test/cubits/chat_cubit_pod_registry_test.dart`, add:

```dart
test('ensurePodRuntime keeps the workspace passed before the tab exists', () {
  final pod = cubit.ensurePodRuntime('s-new', workspaceId: 'ws-1');
  expect(pod.workspaceId, 'ws-1');
  expect(cubit.podRuntime('s-new'), same(pod));
});
```

- [ ] **Step 7: Run the tests**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/send/send_transaction_store_test.dart test/cubits/chat_cubit_pod_registry_test.dart`

Expected: PASS.

- [ ] **Step 8: Commit**

```bash
git add client/lib/services/chat/send/send_transaction_store.dart client/lib/cubits/session/session_pod.dart client/lib/cubits/chat_cubit.dart client/test/services/chat/send/send_transaction_store_test.dart client/test/cubits/chat_cubit_pod_registry_test.dart
git commit -m "feat(send): own send state and transitions in the session pod"
```

---

### Task 4: Send pipeline and ports

**Files:**
- Create: `client/lib/services/chat/send/send_ports.dart`
- Create: `client/lib/services/chat/send/send_pipeline.dart`
- Test: `client/test/services/chat/send/send_pipeline_test.dart`

**Interfaces:**
- Consumes: Task 3 store.
- Produces:
  - `SendProgressSink` with `void worktree(SendWorktreeStep step)`.
  - `SendSessionPort` with `Future<void> ensureSession(SendTransaction tx)`, `Future<void> ensureConnected(SendTransaction tx, {required bool Function() cancelled})`.
  - `SendWorktreePort` with `Future<bool> runWorktree(SendTransaction tx, SendProgressSink progress)` — optional, runs only after the journal is durable.
  - `SendTranscriptPort` with `Future<bool> awaitLanded(SendTransaction tx, {required bool Function() cancelled})` and `Future<bool> hasLanded(SendTransaction tx)`.
  - `SendChannel` with `SendChannelKind get kind; Future<SendChannelResult> deliver(SendTransaction tx);`.
  - `SendChannelResult({required bool accepted, String? mailId, Object? error})`.
  - `SendPorts({required SendSessionPort session, required SendChannel channel, required SendTranscriptPort transcript, SendWorktreePort? worktree})`.
  - `SendPipeline()` and `Future<void> run(SendTransaction tx, SendTransactionStore store, SendPorts ports)`.

- [ ] **Step 1: Write the failing pipeline tests**

Create `client/test/services/chat/send/send_pipeline_test.dart`:

```dart
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_journal.dart';
import 'package:teampilot/services/chat/send/send_pipeline.dart';
import 'package:teampilot/services/chat/send/send_ports.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';
import 'package:teampilot/services/chat/send/send_transaction_store.dart';

import '../../../support/in_memory_filesystem.dart';

class _Session implements SendSessionPort {
  _Session({this.failOn = '', this.onConnect});
  final String failOn;
  final void Function()? onConnect;
  final calls = <String>[];

  @override
  Future<void> ensureSession(SendTransaction tx) async {
    calls.add('session');
    if (failOn == 'session') throw StateError('session failed');
  }

  @override
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {
    calls.add('connect');
    onConnect?.call();
    if (failOn == 'connect') throw StateError('connect failed');
  }
}

class _Worktree implements SendWorktreePort {
  _Worktree({this.result = true, this.fail = false, this.onRun});
  final bool result;
  final bool fail;
  final void Function()? onRun;
  final calls = <String>[];

  @override
  Future<bool> runWorktree(
    SendTransaction tx,
    SendProgressSink progress,
  ) async {
    calls.add('worktree');
    onRun?.call();
    progress.worktree(
      const SendWorktreeStep(phase: SendWorktreePhase.creating),
    );
    if (fail) throw StateError('worktree failed');
    return result;
  }
}

class _Channel implements SendChannel {
  _Channel({this.accepted = true});
  final bool accepted;
  final calls = <String>[];

  @override
  SendChannelKind get kind => SendChannelKind.acp;

  @override
  Future<SendChannelResult> deliver(SendTransaction tx) async {
    calls.add('deliver');
    return SendChannelResult(accepted: accepted, mailId: accepted ? 'm1' : null);
  }
}

class _Transcript implements SendTranscriptPort {
  _Transcript({this.landed = true});
  final bool landed;
  final calls = <String>[];

  @override
  Future<bool> awaitLanded(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {
    calls.add('await');
    return landed;
  }

  @override
  Future<bool> hasLanded(SendTransaction tx) async => landed;
}

class _GateSession implements SendSessionPort {
  _GateSession(this.gate);
  final Completer<void> gate;
  final started = Completer<void>();

  @override
  Future<void> ensureSession(SendTransaction tx) async {}

  @override
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {
    started.complete();
    await gate.future;
  }
}

class _GateChannel implements SendChannel {
  _GateChannel(this.gate);
  final Completer<void> gate;
  final started = Completer<void>();

  @override
  SendChannelKind get kind => SendChannelKind.acp;

  @override
  Future<SendChannelResult> deliver(SendTransaction tx) async {
    started.complete();
    await gate.future;
    return const SendChannelResult(accepted: true);
  }
}

class _GateTranscript implements SendTranscriptPort {
  _GateTranscript(this.gate);
  final Completer<void> gate;
  final started = Completer<void>();

  @override
  Future<bool> awaitLanded(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {
    started.complete();
    await gate.future;
    return true;
  }

  @override
  Future<bool> hasLanded(SendTransaction tx) async => false;
}

class _FailingWrites extends InMemoryFilesystem {
  @override
  Future<void> atomicWrite(String path, String content) async {
    throw StateError('disk full');
  }
}

void main() {
  late InMemoryFilesystem fs;
  late SendJournal journal;
  late SendTransactionStore store;
  late SendPipeline pipeline;

  void buildStore({InMemoryFilesystem? filesystem}) {
    fs = filesystem ?? InMemoryFilesystem();
    journal = SendJournal(fs: fs, rootPath: '/teampilot');
    store = SendTransactionStore(
      journal: journal,
      workspaceId: 'ws',
      sessionId: 's1',
      newId: () => 'tx-1',
      onChanged: (_) {},
    );
  }

  bool journaled() =>
      fs.files.keys.any((path) => path.endsWith('send-journal.json'));

  setUp(() {
    buildStore();
    pipeline = SendPipeline();
  });

  SendTransaction begin() => store.begin(
    SendIntent(
      workspaceId: 'ws',
      sessionId: 's1',
      memberId: 'team-lead',
      text: 'hello',
      origin: SendOrigin.landing,
    ),
  );

  test('journals before worktree, connect, and delivery', () async {
    final tx = begin();
    var journaledAtWorktree = false;
    var journaledAtConnect = false;
    final worktree = _Worktree(onRun: () => journaledAtWorktree = journaled());
    final session = _Session(
      onConnect: () => journaledAtConnect = journaled(),
    );
    final channel = _Channel();
    final transcript = _Transcript();

    await pipeline.run(
      tx,
      store,
      SendPorts(
        session: session,
        channel: channel,
        transcript: transcript,
        worktree: worktree,
      ),
    );

    expect(journaledAtWorktree, isTrue);
    expect(journaledAtConnect, isTrue);
    expect(session.calls, ['session', 'connect']);
    expect(worktree.calls, ['worktree']);
    expect(channel.calls, ['deliver']);
    expect(transcript.calls, ['await']);
    expect(store.state.byId(tx.id), isNull);
    expect(await journal.load('ws', 's1'), isEmpty);
  });

  test('session failure lands in failed without calling the channel', () async {
    final tx = begin();
    final session = _Session(failOn: 'session');
    final channel = _Channel();

    await pipeline.run(
      tx,
      store,
      SendPorts(session: session, channel: channel, transcript: _Transcript()),
    );

    expect(channel.calls, isEmpty);
    expect(store.state.byId(tx.id)!.phase, SendPhase.failed);
    expect(store.state.byId(tx.id)!.failure!.code, SendFailureCode.sessionOpen);
  });

  test('journal write failure fails before connect and delivery', () async {
    buildStore(filesystem: _FailingWrites());
    final tx = begin();
    final session = _Session();
    final channel = _Channel();

    await pipeline.run(
      tx,
      store,
      SendPorts(session: session, channel: channel, transcript: _Transcript()),
    );

    expect(session.calls, ['session']);
    expect(channel.calls, isEmpty);
    expect(store.state.byId(tx.id)!.phase, SendPhase.failed);
    expect(
      store.state.byId(tx.id)!.failure!.code,
      SendFailureCode.journalWrite,
    );
  });

  test('worktree failure fails before connect and delivery', () async {
    final tx = begin();
    final session = _Session();
    final channel = _Channel();

    await pipeline.run(
      tx,
      store,
      SendPorts(
        session: session,
        channel: channel,
        transcript: _Transcript(),
        worktree: _Worktree(fail: true),
      ),
    );

    expect(session.calls, ['session']);
    expect(channel.calls, isEmpty);
    expect(store.state.byId(tx.id)!.failure!.code, SendFailureCode.worktree);
  });

  test('connect failure lands in failed with the connect code', () async {
    final tx = begin();
    final session = _Session(failOn: 'connect');

    await pipeline.run(
      tx,
      store,
      SendPorts(
        session: session,
        channel: _Channel(),
        transcript: _Transcript(),
      ),
    );

    expect(store.state.byId(tx.id)!.failure!.code, SendFailureCode.connect);
  });

  test('delivery rejection lands in failed and is retryable', () async {
    final tx = begin();
    final session = _Session();
    final channel = _Channel(accepted: false);

    await pipeline.run(
      tx,
      store,
      SendPorts(session: session, channel: channel, transcript: _Transcript()),
    );

    expect(store.state.byId(tx.id)!.phase, SendPhase.failed);
    expect(store.state.byId(tx.id)!.failure!.code, SendFailureCode.delivery);
  });

  test('a transcript that never lands keeps the accepted row', () async {
    final tx = begin();

    await pipeline.run(
      tx,
      store,
      SendPorts(
        session: _Session(),
        channel: _Channel(),
        transcript: _Transcript(landed: false),
      ),
    );

    expect(store.state.byId(tx.id)!.phase, SendPhase.accepted);
  });

  test('cancel during connect stops before delivery', () async {
    final tx = begin();
    final gate = Completer<void>();
    final session = _GateSession(gate);
    final channel = _Channel();

    final run = pipeline.run(
      tx,
      store,
      SendPorts(session: session, channel: channel, transcript: _Transcript()),
    );
    await session.started.future;
    pipeline.cancel(tx.id, store);
    gate.complete();
    await run;

    expect(channel.calls, isEmpty);
    expect(store.state.byId(tx.id), isNull);
  });

  test('cancel during delivery removes the row', () async {
    final tx = begin();
    final gate = Completer<void>();
    final channel = _GateChannel(gate);

    final run = pipeline.run(
      tx,
      store,
      SendPorts(
        session: _Session(),
        channel: channel,
        transcript: _Transcript(),
      ),
    );
    await channel.started.future;
    pipeline.cancel(tx.id, store);
    gate.complete();
    await run;

    expect(store.state.byId(tx.id), isNull);
  });

  test('cancel while awaiting landing removes the accepted row', () async {
    final tx = begin();
    final gate = Completer<void>();
    final transcript = _GateTranscript(gate);

    final run = pipeline.run(
      tx,
      store,
      SendPorts(
        session: _Session(),
        channel: _Channel(),
        transcript: transcript,
      ),
    );
    await transcript.started.future;
    pipeline.cancel(tx.id, store);
    gate.complete();
    await run;

    expect(store.state.byId(tx.id), isNull);
  });
}
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/send/send_pipeline_test.dart`

Expected: compilation failure, `SendPipeline`/`SendPorts` not found.

- [ ] **Step 3: Write `send_ports.dart`**

```dart
import 'send_transaction.dart';

class SendChannelResult {
  const SendChannelResult({required this.accepted, this.mailId, this.error});

  final bool accepted;
  final String? mailId;
  final Object? error;
}

class SendProgressSink {
  SendProgressSink(this._onStep);

  final void Function(SendWorktreeStep step) _onStep;

  void worktree(SendWorktreeStep step) => _onStep(step);
}

abstract interface class SendSessionPort {
  Future<void> ensureSession(SendTransaction tx);
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  });
}

/// Optional step between the journal write and connect.
///
/// Kept separate from [SendSessionPort] so the pipeline can prove the
/// transaction is durable before a worktree is created (spec §发送管线).
abstract interface class SendWorktreePort {
  Future<bool> runWorktree(
    SendTransaction tx,
    SendProgressSink progress,
  );
}

abstract interface class SendTranscriptPort {
  Future<bool> awaitLanded(
    SendTransaction tx, {
    required bool Function() cancelled,
  });
  Future<bool> hasLanded(SendTransaction tx);
}

abstract interface class SendChannel {
  SendChannelKind get kind;
  Future<SendChannelResult> deliver(SendTransaction tx);
}

class SendPorts {
  const SendPorts({
    required this.session,
    required this.channel,
    required this.transcript,
    this.worktree,
  });

  final SendSessionPort session;
  final SendChannel channel;
  final SendTranscriptPort transcript;
  final SendWorktreePort? worktree;
}
```

- [ ] **Step 4: Write `send_pipeline.dart`**

```dart
import 'dart:async';

import '../../../utils/logging/logger.dart';
import 'send_ports.dart';
import 'send_transaction.dart';
import 'send_transaction_store.dart';

class SendPipeline {
  SendPipeline();

  final Set<String> _cancelled = <String>{};

  bool isCancelled(String id) => _cancelled.contains(id);

  void cancel(String id, SendTransactionStore store) {
    _cancelled.add(id);
    final phase = store.state.byId(id)?.phase;
    if (phase == null ||
        phase == SendPhase.failed ||
        phase == SendPhase.landed) {
      return;
    }
    store.remove(id);
    unawaited(_persist(store));
  }

  Future<void> run(
    SendTransaction tx,
    SendTransactionStore store,
    SendPorts ports,
  ) async {
    bool cancelled() => isCancelled(tx.id);
    var stage = SendFailureCode.sessionOpen;

    try {
      await ports.session.ensureSession(tx);
      if (cancelled() || store.state.byId(tx.id) == null) return;

      stage = SendFailureCode.journalWrite;
      try {
        await store.persist();
      } on Object catch (error, stackTrace) {
        _logFailure(tx.id, error, stackTrace);
        _fail(tx.id, store, SendFailureCode.journalWrite, error);
        return;
      }
      if (cancelled() || store.state.byId(tx.id) == null) return;

      if (store.state.byId(tx.id)!.phase == SendPhase.submitted) {
        store.transition(tx.id, SendPhase.launching);
      }

      final worktree = ports.worktree;
      if (worktree != null) {
        stage = SendFailureCode.worktree;
        final progress = SendProgressSink((step) {
          final current = store.state.byId(tx.id);
          if (current == null || current.phase != SendPhase.launching) return;
          store.transition(tx.id, SendPhase.launching, worktree: step);
        });
        final ok = await worktree.runWorktree(tx, progress);
        if (cancelled() || store.state.byId(tx.id) == null) return;
        if (!ok) {
          _fail(tx.id, store, SendFailureCode.worktree, null);
          return;
        }
      }

      stage = SendFailureCode.connect;
      await ports.session.ensureConnected(tx, cancelled: cancelled);
      if (cancelled() || store.state.byId(tx.id) == null) return;

      stage = SendFailureCode.delivery;
      store.transition(tx.id, SendPhase.delivering);
      final result = await ports.channel.deliver(tx);
      if (cancelled() || store.state.byId(tx.id) == null) return;
      if (!result.accepted) {
        _fail(tx.id, store, SendFailureCode.delivery, result.error);
        return;
      }
      store.transition(tx.id, SendPhase.accepted, mailId: result.mailId);

      final landed = await ports.transcript.awaitLanded(
        tx,
        cancelled: cancelled,
      );
      if (cancelled() || store.state.byId(tx.id) == null) return;
      if (landed) {
        store.remove(tx.id);
        await _persist(store);
      } else {
        appLogger.i('[send] not landed id=${tx.id}; keeping the bubble');
      }
    } on Object catch (error, stackTrace) {
      if (cancelled()) return;
      _logFailure(tx.id, error, stackTrace);
      _fail(tx.id, store, stage, error);
    } finally {
      _cancelled.remove(tx.id);
    }
  }

  void _logFailure(String id, Object error, StackTrace stackTrace) {
    appLogger.w(
      '[send] pipeline failed id=$id',
      error: error,
      stackTrace: stackTrace,
    );
  }

  void _fail(
    String id,
    SendTransactionStore store,
    SendFailureCode code,
    Object? error,
  ) {
    final current = store.state.byId(id);
    if (current == null) return;
    final phase = current.phase;
    final canFail =
        phase == SendPhase.submitted ||
        phase == SendPhase.launching ||
        phase == SendPhase.delivering ||
        phase == SendPhase.accepted;
    if (!canFail) return;
    store.transition(
      id,
      SendPhase.failed,
      failure: SendFailure(code: code, raw: error?.toString()),
    );
    unawaited(_persist(store));
  }

  Future<void> _persist(SendTransactionStore store) async {
    try {
      await store.persist();
    } on Object catch (error, stackTrace) {
      appLogger.w('[send] journal save failed', error: error, stackTrace: stackTrace);
    }
  }
}
```

Note: only the row's existence must be durable before worktree/connect/delivery. Phase updates are persisted best-effort on failure and on landed; recovery treats `submitted` / `launching` / `delivering` identically, so a stale phase is harmless. `ensureSession` must not create a worktree — the optional `SendWorktreePort` runs after the journal write so the spec's write-ahead ordering holds.

- [ ] **Step 5: Run the tests**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/send/send_pipeline_test.dart`

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add client/lib/services/chat/send/send_ports.dart client/lib/services/chat/send/send_pipeline.dart client/test/services/chat/send/send_pipeline_test.dart
git commit -m "feat(send): add the send pipeline and ports"
```

---

### Task 5: ACP, PTY, and mailbox channels

**Files:**
- Create: `client/lib/services/chat/send/send_channels.dart`
- Create: `client/lib/services/chat/send/send_transcript_probe.dart`
- Modify: `client/lib/cubits/session/acp/acp_chat_runtime_cubit.dart` (`sendPrompt`, `_showUserMessage`, `_userMessage`)
- Test: `client/test/services/chat/send/send_channels_test.dart`
- Test: `client/test/services/chat/send/send_transcript_probe_test.dart`
- Test: `client/test/cubits/chat/acp/acp_chat_runtime_cubit_test.dart` (or the nearest existing ACP runtime test)

**Interfaces:**
- Consumes: Task 4 ports; `AcpChatRuntimeCubit.sendPrompt`.
- Produces:
  - `AcpSendChannel({required bool Function(SendTransaction tx) send})` where the callback returns accepted.
  - `PtySendChannel({required Future<bool> Function(SendTransaction tx) submit})`.
  - `MailboxSendChannel({required Future<String?> Function(SendTransaction tx) send})`.
  - `SendTranscriptProbe({required Future<bool> Function(SendTransaction tx) poll})` with a poll interval.

- [ ] **Step 1: Extend `sendPrompt` with a client turn id**

In `client/lib/cubits/session/acp/acp_chat_runtime_cubit.dart`:

Change `bool sendPrompt(String text)` to `bool sendPrompt(String text, {String? clientTurnId})`. Thread it through `_queuedPrompt`, `_dispatchPrompt`, and `_showUserMessage`.

The queued prompt record becomes `({String text, int serial, String? clientTurnId})`. `_showUserMessage(trimmed, clientTurnId: clientTurnId)` passes `id: clientTurnId` to `_userMessage`; when null, keep the current generated id.

`_showUserMessage` must not drop the explicit id through its tip-text dedupe: when `clientTurnId != null`, skip only if the tip's `id` already equals it; use the text-based `_hasMatchingTipUser` only when no id is supplied. Otherwise a stale optimistic bubble with the same text (for example after `cancelTurn`) makes the transaction's id never appear in the transcript, and `SendTranscriptProbe` waits forever.

Add a unit test in `client/test/cubits/chat/acp/acp_chat_runtime_cubit_test.dart` (reuse its existing ready-runtime helper):

```dart
test('sendPrompt keeps the client turn id on the optimistic user message', () {
  final runtime = _readyRuntime();
  expect(runtime.sendPrompt('hello', clientTurnId: 'turn-1'), isTrue);
  expect(runtime.state.messages.last.id, 'turn-1');
});
```

Also extend the existing "sendPrompt during launching is flushed after start" test to pass `clientTurnId` and assert the flushed bubble keeps that id.

If the existing test harness cannot build a ready runtime, instead assert through a pure helper: extract `AiMessage acpUserMessage(String text, {String? id})` in the same file and test that it uses `id` when provided.

- [ ] **Step 2: Write the failing channel tests**

Create `client/test/services/chat/send/send_channels_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/send/send_channels.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';

SendTransaction _tx() => SendTransaction(
  id: 'turn-1',
  intent: SendIntent(
    workspaceId: 'ws',
    sessionId: 's1',
    memberId: 'm',
    text: 'hello',
    origin: SendOrigin.landing,
  ),
  channel: SendChannelKind.acp,
  phase: SendPhase.delivering,
  createdAt: DateTime.utc(2026, 12, 2),
  updatedAt: DateTime.utc(2026, 12, 2),
);

void main() {
  test('ACP reports accepted with no mail id', () async {
    String? seen;
    final channel = AcpSendChannel(
      (tx) {
        seen = tx.id;
        return true;
      },
    );
    final result = await channel.deliver(_tx());
    expect(result.accepted, isTrue);
    expect(result.mailId, isNull);
    expect(seen, 'turn-1');
  });

  test('ACP refusal is a rejected result, not a throw', () async {
    final channel = AcpSendChannel((_) => false);
    final result = await channel.deliver(_tx());
    expect(result.accepted, isFalse);
  });

  test('PTY submit false is a rejected result', () async {
    final channel = PtySendChannel((_) async => false);
    final result = await channel.deliver(_tx());
    expect(result.accepted, isFalse);
  });

  test('PTY submit true is an accepted result', () async {
    final channel = PtySendChannel((_) async => true);
    final result = await channel.deliver(_tx());
    expect(result.accepted, isTrue);
  });

  test('mailbox carries the mail id', () async {
    final channel = MailboxSendChannel((_) async => 'mail-9');
    final result = await channel.deliver(_tx());
    expect(result.accepted, isTrue);
    expect(result.mailId, 'mail-9');
  });

  test('mailbox empty id is a rejected result with no mail id', () async {
    final channel = MailboxSendChannel((_) async => '');
    final result = await channel.deliver(_tx());
    expect(result.accepted, isFalse);
    expect(result.mailId, isNull);
  });

  test('a throwing callback becomes a rejected result', () async {
    final channel = AcpSendChannel((_) => throw StateError('boom'));
    final result = await channel.deliver(_tx());
    expect(result.accepted, isFalse);
    expect(result.error, isA<StateError>());
  });
}
```

- [ ] **Step 3: Run the test and confirm it fails**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/send/send_channels_test.dart`

Expected: compilation failure, `AcpSendChannel` not found.

- [ ] **Step 4: Write `send_channels.dart`**

```dart
import 'send_intent.dart';
import 'send_ports.dart';
import 'send_transaction.dart';

class AcpSendChannel implements SendChannel {
  AcpSendChannel(this._send);

  final bool Function(SendTransaction tx) _send;

  @override
  SendChannelKind get kind => SendChannelKind.acp;

  @override
  Future<SendChannelResult> deliver(SendTransaction tx) async {
    try {
      return SendChannelResult(accepted: _send(tx));
    } on Object catch (error) {
      return SendChannelResult(accepted: false, error: error);
    }
  }
}

class PtySendChannel implements SendChannel {
  PtySendChannel(this._submit);

  final Future<bool> Function(SendTransaction tx) _submit;

  @override
  SendChannelKind get kind => SendChannelKind.pty;

  @override
  Future<SendChannelResult> deliver(SendTransaction tx) async {
    try {
      return SendChannelResult(accepted: await _submit(tx));
    } on Object catch (error) {
      return SendChannelResult(accepted: false, error: error);
    }
  }
}

class MailboxSendChannel implements SendChannel {
  MailboxSendChannel(this._send);

  final Future<String?> Function(SendTransaction tx) _send;

  @override
  SendChannelKind get kind => SendChannelKind.mailbox;

  @override
  Future<SendChannelResult> deliver(SendTransaction tx) async {
    try {
      final mailId = await _send(tx);
      final accepted = mailId != null && mailId.isNotEmpty;
      return SendChannelResult(
        accepted: accepted,
        mailId: accepted ? mailId : null,
      );
    } on Object catch (error) {
      return SendChannelResult(accepted: false, error: error);
    }
  }
}
```

- [ ] **Step 5: Write `send_transcript_probe.dart`**

```dart
import 'dart:async';

import '../../../utils/logging/logger.dart';
import 'send_ports.dart';
import 'send_transaction.dart';

/// Polls a transcript predicate until the transaction lands or the send is
/// cancelled.
class SendTranscriptProbe implements SendTranscriptPort {
  SendTranscriptProbe({
    required Future<bool> Function(SendTransaction tx) hasLanded,
    this.pollInterval = const Duration(milliseconds: 400),
    this.diagnosticAfter = const Duration(seconds: 90),
  }) : _hasLanded = hasLanded;

  final Future<bool> Function(SendTransaction tx) _hasLanded;
  final Duration pollInterval;
  final Duration diagnosticAfter;

  @override
  Future<bool> hasLanded(SendTransaction tx) => _hasLanded(tx);

  @override
  Future<bool> awaitLanded(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {
    final started = DateTime.now();
    var diagnosed = false;
    final interval = pollInterval <= Duration.zero
        ? const Duration(milliseconds: 1)
        : pollInterval;
    while (true) {
      if (cancelled()) return false;
      var landed = false;
      try {
        landed = await _hasLanded(tx);
      } on Object catch (error, stackTrace) {
        // A read failure must not fail an already-accepted send: keep polling.
        appLogger.w(
          '[send] transcript probe failed id=${tx.id}',
          error: error,
          stackTrace: stackTrace,
        );
      }
      if (landed) return true;
      if (!diagnosed &&
          DateTime.now().difference(started) >= diagnosticAfter) {
        diagnosed = true;
        appLogger.i(
          '[send] transcript not landed after ${diagnosticAfter.inSeconds}s '
          'id=${tx.id}; keeping the bubble',
        );
      }
      await Future<void>.delayed(interval);
    }
  }
}
```

- [ ] **Step 5b: Test the transcript probe**

Create `client/test/services/chat/send/send_transcript_probe_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';
import 'package:teampilot/services/chat/send/send_transcript_probe.dart';

SendTransaction _tx() => SendTransaction(
  id: 'turn-1',
  intent: SendIntent(
    workspaceId: 'ws',
    sessionId: 's1',
    memberId: 'm',
    text: 'hello',
    origin: SendOrigin.landing,
  ),
  channel: SendChannelKind.acp,
  phase: SendPhase.delivering,
  createdAt: DateTime.utc(2026, 12, 2),
  updatedAt: DateTime.utc(2026, 12, 2),
);

void main() {
  test('returns true once the predicate matches', () async {
    var checks = 0;
    final probe = SendTranscriptProbe(
      hasLanded: (tx) async => ++checks >= 2,
      pollInterval: Duration.zero,
    );
    expect(await probe.awaitLanded(_tx(), cancelled: () => false), isTrue);
    expect(checks, 2);
  });

  test('returns false when cancelled before landing', () async {
    final probe = SendTranscriptProbe(
      hasLanded: (tx) async => false,
      pollInterval: Duration.zero,
    );
    expect(await probe.awaitLanded(_tx(), cancelled: () => true), isFalse);
  });

  test('a throwing predicate keeps polling instead of failing', () async {
    var checks = 0;
    final probe = SendTranscriptProbe(
      hasLanded: (tx) async {
        if (++checks < 2) throw StateError('read failed');
        return true;
      },
      pollInterval: Duration.zero,
    );
    expect(await probe.awaitLanded(_tx(), cancelled: () => false), isTrue);
    expect(checks, 2);
  });
}
```

Keep the helper local to each test file; do not import across test files.

- [ ] **Step 6: Run the tests**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/send/send_channels_test.dart test/services/chat/send/send_transcript_probe_test.dart`

Expected: PASS.

- [ ] **Step 7: Commit**

```bash
git add client/lib/services/chat/send/send_channels.dart client/lib/services/chat/send/send_transcript_probe.dart client/lib/cubits/session/acp/acp_chat_runtime_cubit.dart client/test/services/chat/send/send_channels_test.dart client/test/services/chat/send/send_transcript_probe_test.dart client/test/cubits/chat/acp/acp_chat_runtime_cubit_test.dart
git commit -m "feat(send): add ACP, PTY, and mailbox send channels"
```

---

### Task 6: Landing send creates the transaction before the tab opens

**Files:**
- Modify: `client/lib/cubits/chat_cubit.dart` (add `beginSend`, `cancelSend`, `retrySend`, `dismissSend`; own the `SendPipeline`)
- Create: `client/lib/pages/home_workspace/workspace/landing_send_session_port.dart`
- Modify: `client/lib/pages/home_workspace/workspace/workspace_session_actions.dart` (`submitWorkspaceLandingMessage`, `sendTransactionLanded`)
- Modify: `client/lib/pages/home_workspace/workspace/workspace_chat_pane.dart`
- Modify: `client/lib/services/chat/send/send_channels.dart` (`DeferredSendChannel`)
- Test: `client/test/pages/home_workspace/workspace/workspace_session_actions_test.dart` (add cases)
- Test: `client/test/cubits/chat_cubit_send_test.dart`

**Interfaces:**
- Consumes: Tasks 3–5.
- Produces:
  - `SendTransaction ChatCubit.beginSend(SendIntent intent, SendPorts ports)`.
  - `Future<SendPhase> ChatCubit.awaitSendSettled(String sessionId, String id)`.
  - `void ChatCubit.cancelSend(String sessionId, String id)`.
  - `void ChatCubit.retrySend(String sessionId, String id, SendPorts ports)`.
  - `void ChatCubit.dismissSend(String sessionId, String id)`.
  - `LandingSendSessionPort` implementing `SendSessionPort` over the extracted landing create/connect calls.
  - `LandingWorktreePort` implementing `SendWorktreePort`.
  - `sendTransactionLanded(ChatCubit, AppSession, String, SendTransaction)` in `workspace_session_actions.dart`.

- [ ] **Step 1: Write the failing cubit test**

Create `client/test/cubits/chat_cubit_send_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/session/session_phase.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_ports.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';

import '../support/post_frame_test_harness.dart';

void main() {
  late ChatCubit cubit;

  setUp(() {
    setUpTestAppStorage();
    cubit = testChatCubit(executableResolver: () => 'true');
  });

  tearDown(() async {
    await cubit.close();
    tearDownTestAppStorage();
  });

  test('beginSend creates a submitted transaction before any await', () {
    final tx = cubit.beginSend(
      const SendIntent(
        workspaceId: 'ws',
        sessionId: 's1',
        memberId: 'team-lead',
        text: 'hello',
        origin: SendOrigin.landing,
      ),
      SendPorts(
        session: _NoopSession(),
        channel: _NoopChannel(),
        transcript: _NoopTranscript(),
      ),
    );

    expect(tx.phase, SendPhase.submitted);
    expect(cubit.podRuntime('s1')!.state.sends.byId(tx.id), tx);
    expect(cubit.podFor('s1')!.phase, SessionPhase.provisioning);
  });
}
```

Add these fakes at the bottom of the test file:

```dart
class _NoopSession implements SendSessionPort {
  @override
  Future<void> ensureSession(SendTransaction tx) async {}

  @override
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {}
}

class _NoopChannel implements SendChannel {
  @override
  SendChannelKind get kind => SendChannelKind.acp;

  @override
  Future<SendChannelResult> deliver(SendTransaction tx) async =>
      const SendChannelResult(accepted: true);
}

class _NoopTranscript implements SendTranscriptPort {
  @override
  Future<bool> awaitLanded(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async => false;

  @override
  Future<bool> hasLanded(SendTransaction tx) async => false;
}
```

Import `send_ports.dart`.

- [ ] **Step 2: Run it and confirm it fails**

Run: `cd client && dart run tool/run_tests.dart test/cubits/chat_cubit_send_test.dart`

Expected: compilation failure, `beginSend` not found.

- [ ] **Step 3: Add `beginSend` and friends to `ChatCubit`**

```dart
  /// Owned by the cubit (spec §发送管线): entries call [beginSend] and never
  /// construct a pipeline themselves.
  final SendPipeline _sendPipeline = SendPipeline();

  SendTransaction beginSend(SendIntent intent, SendPorts ports) {
    final id = intent.sessionId.trim();
    final pod = ensurePodRuntime(id, workspaceId: intent.workspaceId);
    final store = pod.sendStore;
    if (store == null) {
      throw StateError('SendJournal is not wired for session $id');
    }
    pod.update((p) => p.setPhase(SessionPhase.provisioning));
    final tx = store.begin(intent);
    unawaited(_sendPipeline.run(tx, store, ports));
    return tx;
  }

  void cancelSend(String sessionId, String id) {
    final pod = podRuntime(sessionId);
    final store = pod?.sendStore;
    if (pod != null && store != null) {
      _sendPipeline.cancel(id, store);
    }
    if (pod != null && pod.state.sends.isEmpty && pod.state.phase == SessionPhase.provisioning) {
      pod.update((p) => p.setPhase(SessionPhase.idle));
    }
  }

  void retrySend(String sessionId, String id, SendPorts ports) {
    final pod = podRuntime(sessionId);
    final store = pod?.sendStore;
    if (store == null) return;
    store.retry(id);
    final tx = store.state.byId(id);
    if (tx == null) return;
    unawaited(_sendPipeline.run(tx, store, ports));
  }

  void dismissSend(String sessionId, String id) {
    podRuntime(sessionId)?.sendStore?.remove(id);
  }

  Future<SendPhase> awaitSendSettled(String sessionId, String id) {
    final pod = podRuntime(sessionId);
    final store = pod?.sendStore;
    if (pod == null || store == null) {
      return Future.value(SendPhase.failed);
    }
    final current = store.state.byId(id);
    if (current == null) return Future.value(SendPhase.landed);
    if (current.phase == SendPhase.failed) {
      return Future.value(SendPhase.failed);
    }
    final completer = Completer<SendPhase>();
    void check() {
      final row = store.state.byId(id);
      if (row == null) {
        if (!completer.isCompleted) completer.complete(SendPhase.landed);
        return;
      }
      if (row.phase == SendPhase.failed && !completer.isCompleted) {
        completer.complete(SendPhase.failed);
      }
    }

    pod.addListener(check);
    check();
    return completer.future.whenComplete(() => pod.removeListener(check));
  }
```

Add imports: `send_intent.dart`, `send_ports.dart`, `send_pipeline.dart`, `send_transaction.dart`, and `dart:async` is already imported.

`pod.update` is available on `SessionPod`. Owning the pipeline as a final field means tests that build `testChatCubit()` get a working pipeline with no extra wiring; do not add a `bindSendPipeline` or touch `chat_session_wiring.dart`.

- [ ] **Step 4: Extract the landing session port**

Create `client/lib/pages/home_workspace/workspace/landing_send_session_port.dart`:

```dart
import '../../../services/chat/send/send_ports.dart';
import '../../../services/chat/send/send_transaction.dart';

/// `SendSessionPort` over the landing create/open + connect flow.
///
/// The two callbacks are built in `submitWorkspaceLandingMessage`; they capture
/// the workspace, launch draft, identity, and draft-cleaner so this class stays
/// free of BuildContext.
class LandingSendSessionPort implements SendSessionPort {
  LandingSendSessionPort({
    required this.createAndOpen,
    required this.connect,
  });

  final Future<void> Function() createAndOpen;
  final Future<void> Function({required bool Function() cancelled}) connect;

  @override
  Future<void> ensureSession(SendTransaction tx) => createAndOpen();

  @override
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) => connect(cancelled: cancelled);
}

/// Optional worktree step. Runs after the journal is durable and before
/// connect; the entry supplies the callback so this class stays context-free.
class LandingWorktreePort implements SendWorktreePort {
  LandingWorktreePort(this.run);

  final Future<bool> Function(SendProgressSink progress) run;

  @override
  Future<bool> runWorktree(
    SendTransaction tx,
    SendProgressSink progress,
  ) => run(progress);
}
```

- [ ] **Step 5: Rewrite the landing submit entry**

`submitWorkspaceLandingMessage` must create the transaction **before** the tab is staged. Move `_requestCreateWorkspaceConversation` and `openSession` into the port's `createAndOpen`.

Before `_requestCreateWorkspaceConversation`, resolve only what the intent needs:

```dart
  final plannedSessionId = _uuid.v4();
  final memberId = isPersonal
      ? plannedSessionId
      : (_teamLead(team, session: null)?.id ?? 'team-lead');
  final intent = SendIntent(
    workspaceId: liveWorkspace.workspaceId,
    sessionId: plannedSessionId,
    memberId: memberId,
    text: trimmed,
    origin: SendOrigin.landing,
    channelHint: launch.acp ? SendChannelKind.acp : SendChannelKind.pty,
    workingDirectory: autoWorktree?.worktreePath ?? (workingDirectory ?? ''),
    autoWorktree: autoWorktree,
    purpose: purpose,
    workflowId: workflowId,
  );

  // Temporary until Task 7 deletes the old chat projection: keep the existing
  // landing bubble alive for the current UI.
  chatCubit.beginPendingLandingPrompt(
    sessionId: plannedSessionId,
    text: trimmed,
  );

  late AppSession openedSession;
  final port = LandingSendSessionPort(
    createAndOpen: () async {
      final status = await _requestCreateWorkspaceConversation(
        context,
        liveWorkspace,
        isPersonal: isPersonal,
        sessionTeamId: sessionTeamId,
        simpleIdentity: simpleIdentity,
        workingDirectory: autoWorktree?.worktreePath ?? workingDirectory,
        fixedSessionId: plannedSessionId,
        expertKey: trimmedExpert.isNotEmpty ? trimmedExpert : null,
        preserveWorkbenchView: !switchToTerminal,
        purpose: purpose,
        workflowId: workflowId,
        acp: launch.acp,
        scheduleConnect: false,
      );
      if (status != SessionOpenStatus.opened) {
        if (status != null && context.mounted) {
          _handleSessionOpenStatus(
            context,
            status,
            blockedMixedMessage: l10n.mixed.workspaceCreateSessionBlocked,
          );
        }
        throw StateError('landing session open failed: $status');
      }
      if (context.mounted) {
        context.read<WorkbenchCubit>().openSession(
          liveWorkspace.workspaceId,
          plannedSessionId,
        );
      }
      onSessionOpened?.call(plannedSessionId);
      final lookedUp = await _sessionById(
        chatCubit: chatCubit,
        repo: repo,
        sessionId: plannedSessionId,
        workspaceId: liveWorkspace.workspaceId,
      );
      final staged = lookedUp ??
          chatCubit.tabStore
              .getOpenTabBySessionId(plannedSessionId)
              ?.persistedSession;
      if (staged == null) {
        throw StateError('landing session missing after open');
      }
      openedSession = staged;
      await applyLandingPromptTitleBestEffort(
        chatCubit: chatCubit,
        sessionId: staged.sessionId,
        prompt: trimmed,
      );
    },
    connect: ({required cancelled}) async {
      await chatCubit.enqueueDeferredCreateConnect(plannedSessionId);
      await _ensureLandingSessionConnected(
        chatCubit: chatCubit,
        session: openedSession,
        memberId: memberId,
        aborted: cancelled,
      );
    },
  );

  final worktree = LandingWorktreePort((report) async {
    if (autoWorktree == null && !autoCreateWorktree) return true;
    final capturedWorktree = worktreeCubit;
    final capturedPlan = autoWorktree;
    return runAutoWorktreeBeforeLaunch(
      enabled: true,
      plan: autoWorktree,
      fallbackDirectory: workingDirectory,
      add: (plan) {
        final service = git;
        if (service == null) {
          return Future.value(
            const WorktreeAddLog(
              ok: false,
              log: 'git executable not found on PATH',
            ),
          );
        }
        return service.addLogged(
          plan.mainRepoPath,
          plan.worktreePath,
          branch: plan.branch,
          baseRef: plan.baseOid,
        );
      },
      onStatus: (phase, log) {
        switch (phase) {
          case WorktreeLaunchPhase.creating:
            chatCubit.beginWorktreeLaunch(plannedSessionId);
          case WorktreeLaunchPhase.created:
            chatCubit.completeWorktreeLaunch(plannedSessionId, log: log);
          case WorktreeLaunchPhase.failed:
            chatCubit.failWorktreeLaunch(plannedSessionId, log: log);
        }
      },
      cancelled: () => false,
      onCreated: capturedWorktree == null || capturedPlan == null
          ? null
          : () async {
              await capturedWorktree.load(
                capturedPlan.mainRepoPath,
                force: true,
              );
              capturedWorktree.setCurrentWorktree(capturedPlan.worktreePath);
            },
    );
  });

  chatCubit.beginSend(
    intent,
    SendPorts(
      session: port,
      worktree: worktree,
      channel: DeferredSendChannel((tx) {
        if (landingPromptUsesAcp(openedSession, memberId)) {
          return AcpSendChannel((tx) {
            final tab = chatCubit.tabStore
                .getOpenTabBySessionId(openedSession.sessionId);
            final runtime = tab == null
                ? null
                : acpRuntimeForView(
                    session: openedSession,
                    tab: tab,
                    selectedMemberId: memberId,
                  );
            return runtime?.sendPrompt(
                  tx.intent.text,
                  clientTurnId: tx.id,
                ) ??
                false;
          });
        }
        return PtySendChannel((tx) async {
          return deliverWorkspaceLandingPrompt(
            session: openedSession,
            acpRuntime: null,
            memberId: memberId,
            message: tx.intent.text,
            ptySubmit: (sid, mid, msg) => chatCubit.sessionRuntime
                .deliverUserCommandToMember(sid, mid, msg, directToPty: true),
          );
        });
      }),
      transcript: SendTranscriptProbe(
        hasLanded: (tx) => sendTransactionLanded(
          chatCubit,
          openedSession,
          memberId,
          tx,
        ),
      ),
    ),
  );
  return true;
```

Add `DeferredSendChannel` to `send_channels.dart`:

```dart
class DeferredSendChannel implements SendChannel {
  DeferredSendChannel(this._resolve);

  final SendChannel Function(SendTransaction tx) _resolve;

  @override
  SendChannelKind get kind => SendChannelKind.acp;

  @override
  Future<SendChannelResult> deliver(SendTransaction tx) =>
      _resolve(tx).deliver(tx);
}
```

Add the landed helper to `workspace_session_actions.dart` (public; Task 7's chat page imports it from there):

```dart
Future<bool> sendTransactionLanded(
  ChatCubit chat,
  AppSession session,
  String memberId,
  SendTransaction tx,
) async {
  final tab = chat.tabStore.getOpenTabBySessionId(session.sessionId);
  final runtime = tab == null
      ? null
      : acpRuntimeForView(
          session: session,
          tab: tab,
          selectedMemberId: memberId,
        );
  if (runtime != null) {
    return runtime.state.messages.any(
      (m) => m.role == AiRole.user && m.id == tx.id,
    );
  }
  final seat = chat.podRuntime(session.sessionId)
      ?.history
      ?.memberSeat(sessionId: session.sessionId, memberId: memberId);
  final messages = seat?.loadedMessages ?? const <AiMessage>[];
  return messages.any(
    (m) =>
        m.role == AiRole.user &&
        m.parts.whereType<AiTextPart>().map((p) => p.text).join().trim() ==
            tx.intent.text.trim() &&
        !m.createdAt.isBefore(tx.createdAt.subtract(const Duration(seconds: 2))),
  );
}
```

Delete the old `beginPendingLandingPrompt` call from the *old* location (line 637 of the original file), `persistHistoryPending`, `queueAcpLandingPromptDuringConnect`, and `clearPendingLandingPrompt` from this function. The temporary call above is the only surviving one until Task 7.

Set `scheduleConnect: false` in `_requestCreateWorkspaceConversation` and let the port's `connect` run `enqueueDeferredCreateConnect` before `_ensureLandingSessionConnected`; this preserves the worktree-before-connect gate without a second connect path.

- [ ] **Step 6: Update `workspace_chat_pane.dart`**

`WorkspaceChatPane._submit` keeps `onSessionOpened` (now fired inside `createAndOpen`). Keep the draft cleanup after `_submit` returns true. No other change.

- [ ] **Step 7: Run the tests**

Run: `cd client && dart run tool/run_tests.dart test/cubits/chat_cubit_send_test.dart test/pages/home_workspace/workspace/workspace_session_actions_test.dart`

The rewrite intentionally removes the old synchronous delivery contract, so these existing landing tests no longer describe the code and must be deleted (Task 7/8 reintroduce equivalents at the widget level):
- `a stopped auto-worktree gate marks the pending history record failed`
- `a stopped auto-worktree gate keeps the ACP prompt bubble`
- any other case in this file that asserts `persistCalls`, `failedPending`, `enqueued`, `discarded`, or `pendingLandingPrompts` for the landing send path.

Add one replacement case: with the harness, after `submitWorkspaceLandingMessage` returns true, assert `chat.podFor(plannedSessionId)!.sends.head` is a `submitted` transaction carrying the text — proving the transaction exists before the tab is staged. If the harness cannot observe the id, at minimum assert `beginSend` ran (a submitted transaction exists in the pod for the new session).

- [ ] **Step 8: Commit**

```bash
git add client/lib/cubits/chat_cubit.dart client/lib/pages/home_workspace/workspace/landing_send_session_port.dart client/lib/pages/home_workspace/workspace/workspace_session_actions.dart client/lib/pages/home_workspace/workspace/workspace_chat_pane.dart client/lib/services/chat/send/send_channels.dart client/test/cubits/chat_cubit_send_test.dart client/test/pages/home_workspace/workspace/workspace_session_actions_test.dart
git commit -m "feat(send): start landing sends as transactions"
```

---

### Task 7: Chat renders transactions from the first frame

**Files:**
- Create: `client/lib/services/chat/send/send_status_resolver.dart`
- Modify: `client/lib/pages/chat/session_chat_message_area.dart`
- Modify: `client/lib/pages/chat/session_history_review_messages.dart`
- Modify: `client/lib/pages/chat/session_history_thread.dart`
- Test: `client/test/pages/chat/session_history_review_messages_test.dart` (extend the existing harness)
- Test: `client/test/services/chat/send/send_status_resolver_test.dart`
- Test: `client/test/support/send_fixtures.dart`

**Interfaces:**
- Consumes: `SendState`/`SendTransaction`, `SessionLiveStatus`.
- Produces: `SessionLiveStatus resolveSendStatus({required SendState sends, required SessionPhase phase, required String? provisioningLabel, required bool turnInProgress, required bool sessionHasLeases, required String? backgroundLabel})`.

- [ ] **Step 1: Write the resolver unit tests**

Create `client/test/services/chat/send/send_status_resolver_test.dart`. Cover all nine precedence rows — failed head, failed worktree, provisioning, worktree creating, running-while-turn-in-progress, active transaction, background leases (label and empty), launching fallback, idle, and a landed head being invisible — plus the "turn in progress but not running still shows Starting" case.

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/session/session_phase.dart';
import 'package:teampilot/models/session_live_status.dart';
import 'package:teampilot/services/chat/send/send_status_resolver.dart';
import 'package:teampilot/services/chat/send/send_state.dart';

import '../../support/send_fixtures.dart';

void main() {
  test('failed head wins over everything', () {
    final status = resolveSendStatus(
      sends: SendState(transactions: [failedTx()]),
      phase: SessionPhase.provisioning,
      provisioningLabel: 'preparing',
      turnInProgress: true,
      sessionHasLeases: true,
      backgroundLabel: null,
    );
    expect(status, isA<NoSessionLiveStatus>());
  });

  test('provisioning label wins over an active transaction', () {
    final status = resolveSendStatus(
      sends: SendState(transactions: [activeTx()]),
      phase: SessionPhase.provisioning,
      provisioningLabel: '正在准备远程环境…',
      turnInProgress: false,
      sessionHasLeases: false,
      backgroundLabel: null,
    );
    expect(status, isA<SessionProvisioningStatus>());
  });

  test('an active transaction shows Starting', () {
    final status = resolveSendStatus(
      sends: SendState(transactions: [activeTx()]),
      phase: SessionPhase.provisioning,
      provisioningLabel: null,
      turnInProgress: false,
      sessionHasLeases: false,
      backgroundLabel: null,
    );
    expect(status, isA<SessionStartingStatus>());
  });

  test('a working turn shows Running even with an accepted transaction', () {
    final status = resolveSendStatus(
      sends: SendState(transactions: [acceptedTx()]),
      phase: SessionPhase.running,
      provisioningLabel: null,
      turnInProgress: true,
      sessionHasLeases: false,
      backgroundLabel: null,
    );
    expect(status, isA<SessionRunningStatus>());
  });
}
```

Create `client/test/support/send_fixtures.dart` with `activeTx()`, `acceptedTx()`, and `failedTx()` helpers:

```dart
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';

SendTransaction _tx(String text, {SendPhase phase = SendPhase.submitted}) =>
    SendTransaction(
      id: 'turn-$text',
      intent: SendIntent(
        workspaceId: 'ws',
        sessionId: 's1',
        memberId: 'team-lead',
        text: text,
        origin: SendOrigin.landing,
      ),
      channel: SendChannelKind.acp,
      phase: phase,
      createdAt: DateTime.utc(2026, 12, 2, 8),
      updatedAt: DateTime.utc(2026, 12, 2, 8),
    );

SendTransaction activeTx() => _tx('hello');
SendTransaction acceptedTx() => _tx('hello', phase: SendPhase.accepted);
SendTransaction failedTx() => _tx('hello', phase: SendPhase.failed);
```

- [ ] **Step 2: Extend the existing review harness**

In `client/test/pages/chat/session_history_review_messages_test.dart`, change `_harness` to:

```dart
Widget _harness({
  required AiHistoryState state,
  required AiThreadRuntime runtime,
  Map<String, FailedMessageStatus> pendingDeliveryStatuses = const {},
  ValueChanged<String>? onRetryFailedMessage,
  SendState sends = const SendState(),
  SessionLiveStatus sendStatus = const NoSessionLiveStatus(),
  SessionHistoryLiveChrome liveChrome = SessionHistoryLiveChrome.none,
  String? provisioningLabel,
  WorktreeLaunchStatus? worktreeLaunch,
  bool worktreeTaskLaunching = false,
}) {
  return MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    locale: const Locale('zh'),
    theme: ThemeData(extensions: [AiMessageTheme.test()]),
    home: Scaffold(
      body: SizedBox(
        width: 600,
        height: 400,
        child: SessionHistoryReviewMessages(
          state: state,
          runtime: runtime,
          onRetry: () {},
          onLoadOlder: () async {},
          sends: sends,
          sendStatus: sendStatus,
          pendingDeliveryStatuses: pendingDeliveryStatuses,
          onRetryFailedMessage: onRetryFailedMessage,
          liveChrome: liveChrome,
          provisioningLabel: provisioningLabel,
          worktreeLaunch: worktreeLaunch,
          worktreeTaskLaunching: worktreeTaskLaunching,
          blockRegistry: _testBlocks,
        ),
      ),
    ),
  );
}
```

Add `import 'package:teampilot/models/session_live_status.dart';` and `import 'package:teampilot/services/chat/send/send_state.dart';` and `import '../../support/send_fixtures.dart';`.

Append the regression test:

```dart
testWidgets(
  'empty history with an active send paints the bubble and Starting on the first pump',
  (tester) async {
    final runtime = ExternalStoreAiThreadRuntime();
    await tester.pumpWidget(
      _harness(
        state: const AiHistoryState(status: AiHistoryViewStatus.empty),
        runtime: runtime,
        sends: SendState(transactions: [activeTx()]),
        sendStatus: const SessionStartingStatus(),
      ),
    );
    await tester.pump();

    expect(find.text('hello'), findsOneWidget);
    expect(find.text('启动中…'), findsOneWidget);
    expect(find.text('该成员暂无历史消息。'), findsNothing);
  },
);
```

- [ ] **Step 3: Run and confirm they fail**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/send/send_status_resolver_test.dart test/pages/chat/session_history_review_messages_test.dart`

Expected: compilation failure / the empty pane is still rendered.

- [ ] **Step 4: Write the resolver**

```dart
import '../../../models/session_live_status.dart';
import '../../../cubits/session/session_phase.dart';
import 'send_state.dart';
import 'send_transaction.dart';

SessionLiveStatus resolveSendStatus({
  required SendState sends,
  required SessionPhase phase,
  required String? provisioningLabel,
  required bool turnInProgress,
  required bool sessionHasLeases,
  required String? backgroundLabel,
}) {
  final head = sends.head;
  if (head != null) {
    if (head.phase == SendPhase.failed) {
      return const NoSessionLiveStatus();
    }
    if (head.worktree.phase == SendWorktreePhase.failed) {
      return const NoSessionLiveStatus();
    }
  }
  final provisioning = provisioningLabel?.trim() ?? '';
  if (provisioning.isNotEmpty) return SessionProvisioningStatus(provisioning);
  if (head != null && head.worktree.phase == SendWorktreePhase.creating) {
    return const SessionStartingStatus();
  }
  // Running only once the session really is running: `turnInProgress` also
  // covers submit/connect windows where the send is still starting.
  if (turnInProgress && phase.isRunning) return const SessionRunningStatus();
  if (head != null) return const SessionStartingStatus();
  if (sessionHasLeases) {
    final label = backgroundLabel?.trim() ?? '';
    return SessionBackgroundStatus(label.isEmpty ? null : label);
  }
  if (phase.isLaunching) return const SessionStartingStatus();
  return const NoSessionLiveStatus();
}
```

- [ ] **Step 5: Project transactions into the chat area**

In `session_chat_message_area.dart`:

- Replace `final pendingUserText = seatSelect<ChatCubit, String>(...)` with:

```dart
final sends = seatSelect<ChatCubit, SendState>(
  context,
  (c) => c.podFor(sid)?.sends ?? const SendState(),
);
```

- Remove `suppressEmptyPane` and `pendingUserText` from the `SessionHistoryReviewMessages` call; pass `sends: sends`.
- Compute `turnInFlight` as `historyTurnInFlight(...) || remoteBusy` as today, then pass `turnInProgress: turnInFlight`.
- Read `provisioningLabel` as today.

In `session_history_review_messages.dart`:

- Add `required this.sends` and `final SendState sends`.
- `_showThread` becomes:

```dart
bool get _showThread {
  if (rewind?.holdTranscript == true || rewind?.seatEdit.pending != null) {
    return true;
  }
  if (_status == AiHistoryViewStatus.refreshing) return true;
  if (runtime.messages.isNotEmpty) return true;
  // A history error still owns the pane — never hide it behind a bubble.
  if (sends.visible.isNotEmpty && _status != AiHistoryViewStatus.error) {
    return true;
  }
  if (worktreeLaunch != null) return true;
  return false;
}
```

- Remove `_status`'s `suppressEmptyPane` branch: `AiHistoryViewStatus get _status => state.status;`.
- Forward `sends` to `SessionHistoryThread`.

In `session_history_thread.dart`:

- Add `required this.sends` (`SendState`).
- Replace the `pendingUserText` overlay block with:

```dart
var sendOrder = 10;
for (final tx in widget.sends.visible) {
  if (_hasLandedSend(base, tx)) continue;
  overlays.add(
    TranscriptOverlay(
      entry: MessageEntry(
        AiMessage(
          id: tx.id,
          role: AiRole.user,
          parts: [AiTextPart(text: tx.intent.text)],
        ),
      ),
      anchor: const TranscriptTailAnchor(),
      order: sendOrder++,
    ),
  );
}
```

Add:

```dart
bool _hasLandedSend(List<AiMessage> messages, SendTransaction tx) {
  final cutoff = tx.createdAt.subtract(const Duration(seconds: 2));
  final text = tx.intent.text.trim();
  return messages.any((m) {
    if (m.role != AiRole.user) return false;
    if (m.id == tx.id) return true;
    final createdAt = m.createdAt;
    // An unknown timestamp cannot be proven stale; only a timestamp before
    // the send's window disqualifies the text match.
    if (createdAt != null && createdAt.isBefore(cutoff)) return false;
    return m.parts.whereType<AiTextPart>().any((p) => p.text.trim() == text);
  });
}
```

A transaction bubble must drop only when the runtime owns *that* turn (ACP by id, PTY by text inside the send's window) — never by text across all history, or sending the same prompt twice hides the second first-frame bubble.

- Remove `kSessionHistoryPendingLandingUserId` and `pendingUserText`; keep `liveChrome` and `provisioningLabel` as fallbacks for the non-send paths.

- [ ] **Step 6: Feed the resolver into the message area**

Replace `effectiveLiveChrome` computation in `session_chat_message_area.dart` with:

```dart
final podPhase = seatSelect<ChatCubit, SessionPhase?>(
  context,
  (c) => c.podFor(sid)?.phase,
);
final sendStatus = resolveSendStatus(
  sends: sends,
  phase: sessionConnecting ? SessionPhase.connecting : (podPhase ?? SessionPhase.idle),
  provisioningLabel: provisioningLabel,
  turnInProgress: turnInFlight,
  sessionHasLeases: sessionHasLeases,
  backgroundLabel: backgroundLabel,
);
```

Add `final SessionLiveStatus sendStatus;` to `SessionHistoryThread` (default `const NoSessionLiveStatus()`), pass it from the review widget, and use it in `_composeOverlays`:

```dart
final failedHead = widget.sends.head?.phase == SendPhase.failed;
final liveStatus = widget.sendStatus is NoSessionLiveStatus
    ? (failedHead
          ? const NoSessionLiveStatus()
          : resolveSessionLiveStatus(
              liveChrome: widget.liveChrome,
              provisioningLabel: widget.provisioningLabel,
              backgroundLabel: widget.backgroundLabel,
              worktreeLaunch: status,
              worktreeTaskLaunching: widget.worktreeTaskLaunching,
              pendingEdit: _pendingEdit != null,
            ))
    : widget.sendStatus;
```

`NoSessionLiveStatus` is both the resolver's "nothing" result and the "fall through to legacy chrome" sentinel, so a failed head must skip the fallback explicitly.

Pass `sendStatus` from `SessionHistoryReviewMessages` to `SessionHistoryThread`. Add `this.sendStatus = const NoSessionLiveStatus()` (`SessionLiveStatus`) to `SessionHistoryReviewMessages` and forward it; this keeps existing call sites and the harness compiling. Keep the existing `WorktreeLaunchRows` block until Task 9.

The pod notifier must rebuild this subtree: `ChatWorkbench` already wraps the body in `wrapPodDependentBody`, so `podFor(sid)` re-reads after every send transition. If a test host mounts `SessionChatView` without that wrapper, wrap the message area in `ListenableBuilder(listenable: chat.podRegistry, builder: ...)` so the first-frame test observes the live state.

Delete the temporary `beginPendingLandingPrompt` call from `submitWorkspaceLandingMessage`: the transaction bubble is now the only bubble source.

- [ ] **Step 7: Run the tests**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/send/send_status_resolver_test.dart test/pages/chat/session_history_review_messages_test.dart`

Expected: PASS; the regression test finds the bubble and `启动中…` and not the empty copy.

- [ ] **Step 8: Commit**

```bash
git add client/lib/services/chat/send/send_status_resolver.dart client/lib/pages/chat/session_chat_message_area.dart client/lib/pages/chat/session_history_review_messages.dart client/lib/pages/chat/session_history_thread.dart client/test/services/chat/send/send_status_resolver_test.dart client/test/pages/chat/session_history_review_messages_test.dart client/test/support/send_fixtures.dart
git commit -m "feat(send): render sends from the first chat frame"
```

---

### Task 8: Failure, retry, stop, and restart recovery

**Files:**
- Modify: `client/lib/services/chat/send/send_transaction_store.dart` (add `restoreWithRecovery`)
- Modify: `client/lib/services/chat/send/send_pipeline.dart` (bind ports for retry)
- Modify: `client/lib/cubits/chat_cubit.dart` (store per-transaction ports; optional ports on retry)
- Create: `client/lib/pages/chat/send_failure_row.dart`
- Modify: `client/lib/pages/chat/transcript_block_registry.dart` (`kTranscriptSendFailureKind`)
- Modify: `client/lib/pages/chat/session_history_thread.dart` (failed bubble block)
- Modify: `client/lib/pages/chat/session_chat_message_area.dart` (per-instance registry + `onRetrySend`)
- Modify: `client/lib/pages/chat/session_chat_view.dart` (`_retrySend`, Stop, recovery)
- Test: `client/test/services/chat/send/send_recovery_test.dart`
- Test: `client/test/pages/chat/session_chat_send_retry_test.dart`

**Interfaces:**
- Consumes: Task 7 projection.
- Produces: `Future<void> SendTransactionStore.restoreWithRecovery({required Future<bool> Function(SendTransaction tx) hasLanded})`.

- [ ] **Step 1: Write the recovery test**

```dart
test('accepted rows with no landed turn become interrupted failures', () async {
  final working = store.begin(_intent());
  store.transition(working.id, SendPhase.launching);
  store.transition(working.id, SendPhase.delivering);
  store.transition(working.id, SendPhase.accepted);
  await store.persist();

  final restored = SendTransactionStore(
    journal: journal,
    workspaceId: 'ws',
    sessionId: 's1',
    newId: () => 'never',
    onChanged: (_) {},
  );
  await restored.restoreWithRecovery(hasLanded: (_) async => false);

  expect(restored.state.transactions.single.phase, SendPhase.failed);
  expect(
    restored.state.transactions.single.failure!.code,
    SendFailureCode.interrupted,
  );
});
```

Add a second case where `hasLanded` returns true and the row is removed.

- [ ] **Step 2: Implement recovery**

```dart
Future<bool> restoreWithRecovery({
  required Future<bool?> Function(SendTransaction tx) hasLanded,
}) async {
  final rows = await _journal.load(workspaceId, sessionId);
  final next = <SendTransaction>[];
  var resolved = true;
  for (final tx in rows) {
    switch (tx.phase) {
      case SendPhase.submitted:
      case SendPhase.launching:
      case SendPhase.delivering:
        next.add(_interrupted(tx));
      case SendPhase.accepted:
        final landed = await hasLanded(tx);
        if (landed == true) continue;
        if (landed == null) {
          resolved = false;
          next.add(tx);
          continue;
        }
        next.add(_interrupted(tx));
      case SendPhase.failed:
        next.add(tx);
      case SendPhase.landed:
      case SendPhase.cancelled:
        continue;
    }
  }
  _set(SendState(transactions: List.unmodifiable(next)));
  await _journal.save(workspaceId, sessionId, _state);
  return resolved;
}
```

`hasLanded` returns `bool?`: `null` means the transcript cannot answer yet (ACP not hydrated), so the row stays `accepted` and recovery reports itself unresolved; the caller keeps its latch open and runs again after hydration.

- [ ] **Step 3: Wire recovery when Chat binds a seat**

In `session_chat_view.dart._bindSeat` (or the first post-frame history load), after the seat's first load completes:

```dart
Future<void> _recoverSendsOnce(ChatCubit chat) async {
  if (_sendRecoveryDone) return;
  final store = chat.podRuntime(widget.session.sessionId)?.sendStore;
  if (store == null) return;
  // Never rebuild from the journal over live in-memory rows.
  if (!store.state.isEmpty) {
    _sendRecoveryDone = true;
    return;
  }
  _sendRecoveryDone = await store.restoreWithRecovery(
    hasLanded: (tx) => _recoverHasLanded(chat, tx),
  );
}

Future<bool?> _recoverHasLanded(ChatCubit chat, SendTransaction tx) async {
  final tab = chat.tabStore.getOpenTabBySessionId(widget.session.sessionId);
  final runtime = tab == null
      ? null
      : acpRuntimeForView(
          session: widget.session,
          tab: tab,
          selectedMemberId: widget.selectedMemberId,
        );
  if (runtime != null &&
      !runtime.state.historyHydrated &&
      runtime.state.messages.isEmpty) {
    return null; // unknown: keep the row accepted, retry after hydration
  }
  return sendTransactionLanded(
    chat,
    widget.session,
    widget.selectedMemberId,
    tx,
  );
}
```

Gate it with a per-view `_sendRecoveryDone` bool (set from the `restoreWithRecovery` result so an unresolved row retries on the next load).

Make `LandingSendSessionPort.createAndOpen` idempotent for retries: if `chatCubit.tabStore.getOpenTabBySessionId(plannedSessionId)` or `_sessionById(...)` already returns the session, skip `_requestCreateWorkspaceConversation` and go straight to `openSession` + title. Without this guard, retrying a `failed(sessionOpen)` row creates a second session document.

- [ ] **Step 4: Add the failed bubble + retry**

There is no `AiErrorPart`; a failed send is a transcript block, not an `AiMessage` part. Add `const String kTranscriptSendFailureKind = 'transcript.sendFailure';` in `transcript_block_registry.dart` and a new widget `client/lib/pages/chat/send_failure_row.dart`:

```dart
class SendFailureRow extends StatelessWidget {
  const SendFailureRow({super.key, required this.tx, required this.onRetry});

  final SendTransaction tx;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.session;
    return _SendFailureCard(
      text: tx.intent.text,
      message: sendFailureText(context, tx.failure?.code),
      retryLabel: l10n.sendFailureRetry,
      onRetry: onRetry,
    );
  }
}

String sendFailureText(BuildContext context, SendFailureCode? code) {
  final l10n = context.l10n.session;
  return switch (code) {
    SendFailureCode.journalWrite => l10n.sendFailureJournalWrite,
    SendFailureCode.sessionOpen => l10n.sendFailureSessionOpen,
    SendFailureCode.worktree => l10n.sendFailureWorktree,
    SendFailureCode.connect => l10n.sendFailureConnect,
    SendFailureCode.delivery => l10n.sendFailureDelivery,
    SendFailureCode.interrupted => l10n.sendFailureInterrupted,
    null => l10n.sendFailureFailed,
  };
}
```

`_SendFailureCard` is a small `Column` (the prompt text, the failure copy, a `TextButton`) styled like a user bubble; keep it in the same file.

In `session_history_thread.dart`, for each visible transaction:

```dart
for (final tx in widget.sends.visible) {
  if (_hasLandedSend(base, tx)) continue;
  if (tx.phase == SendPhase.failed) {
    overlays.add(
      TranscriptOverlay(
        entry: BlockEntry(
          id: 'send-failure-${tx.id}',
          kind: kTranscriptSendFailureKind,
          payload: tx,
        ),
        anchor: const TranscriptTailAnchor(),
        order: sendOrder++,
      ),
    );
    continue;
  }
  // ...existing MessageEntry bubble...
}
```

`SessionChatMessageArea` gains `required this.onRetrySend` (`void Function(String id)`) and builds its registry per instance:

```dart
TranscriptBlockRegistry(
  {
    kTranscriptWorktreeStepKind: (context, entry) =>
        WorktreeLaunchRows(status: entry.payload as WorktreeLaunchStatus),
    kTranscriptSendFailureKind: (context, entry) => SendFailureRow(
      tx: entry.payload as SendTransaction,
      onRetry: () => onRetrySend((entry.payload as SendTransaction).id),
    ),
  },
)
```

`SessionChatView` passes `onRetrySend: _retrySend`.

- [ ] **Step 4b: Let retry reuse the transaction's ports**

`ChatCubit.beginSend` records the ports per transaction id:

```dart
final Map<String, SendPorts> _sendPorts = {};

// in beginSend, before starting the run:
_sendPorts[tx.id] = ports;
```

`retrySend` prefers them, so a landing retry reuses `LandingSendSessionPort` (whose `createAndOpen` is now idempotent) instead of the history ports:

```dart
void retrySend(String sessionId, String id, {SendPorts? ports}) {
  final pod = podRuntime(sessionId);
  final store = pod?.sendStore;
  if (pod == null || store == null) return;
  final resolved = _sendPorts[id] ?? ports;
  if (resolved == null) return;
  store.retry(id);
  final tx = store.state.byId(id);
  if (tx == null) return;
  _runSend(pod, store, tx, resolved);
}
```

Drop the mapping when the row leaves the store (landed/cancelled/dismissed) — after `_runSend` settles, `if (store.state.byId(tx.id) == null) _sendPorts.remove(tx.id);`, and in `dismissSend`/`cancelSend`.

`SessionChatView._retrySend(String id)` calls `chat.retrySend(sessionId, id, ports: _historySendPorts())`; `_historySendPorts` is the extracted builder from Step 4 (history compose path) and is only the fallback for rows recovered after a restart.

- [ ] **Step 5: Stop**

In `SessionChatView`, replace the existing Stop branch that calls `endOperatorDeliveryInFlight` with:

```dart
chat.cancelSend(widget.session.sessionId, tx.id);
final text = tx.intent.text;
_controller.text = text; // draft restore
```

Keep `endOperatorDeliveryInFlight` for the PTY turn stop path; the transaction cancel is the send-phase stop.

- [ ] **Step 6: Add l10n**

In `client/lib/i18n/session_en.i18n.json`:

```json
"sendFailureFailed": "Send did not complete",
"sendFailureRetry": "Retry",
"sendFailureJournalWrite": "Could not record the message",
"sendFailureSessionOpen": "Could not open the conversation",
"sendFailureWorktree": "Could not create the worktree",
"sendFailureConnect": "Could not start the agent",
"sendFailureDelivery": "Could not deliver the message",
"sendFailureInterrupted": "The app interrupted this send"
```

In `client/lib/i18n/session_zh.i18n.json`:

```json
"sendFailureFailed": "发送未完成",
"sendFailureRetry": "重试",
"sendFailureJournalWrite": "无法记录这条消息",
"sendFailureSessionOpen": "无法打开这个会话",
"sendFailureWorktree": "无法创建 worktree",
"sendFailureConnect": "无法启动智能体",
"sendFailureDelivery": "无法投递这条消息",
"sendFailureInterrupted": "应用中断了这次发送"
```

Run `cd client && dart run tool/generate_l10n.dart`.

- [ ] **Step 7: Run the tests**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/send/send_recovery_test.dart test/pages/chat/session_chat_send_retry_test.dart`

Expected: PASS.

- [ ] **Step 8: Commit**

```bash
git add -A client/lib/services/chat/send client/lib/cubits/chat_cubit.dart client/lib/pages/chat client/lib/i18n client/test/services/chat/send client/test/pages/chat
git commit -m "feat(send): recover, retry, and stop sends"
```

---

### Task 9: Fold worktree steps into the transaction

**Files:**
- Modify: `client/lib/cubits/chat_state.dart` (delete `worktreeLaunches`)
- Modify: `client/lib/cubits/chat_cubit.dart` (delete `beginWorktreeLaunch`/`completeWorktreeLaunch`/`failWorktreeLaunch`)
- Modify: `client/lib/pages/home_workspace/workspace/workspace_session_actions.dart`
- Modify: `client/lib/pages/chat/session_history_thread.dart`
- Modify: `client/lib/pages/chat/worktree_launch_rows.dart`
- Test: `client/test/pages/chat/session_send_worktree_test.dart`

**Interfaces:**
- Consumes: `SendWorktreeStep`, `SendProgressSink`.
- Produces: the thread renders `SendWorktreeStep` from the head transaction; `WorktreeLaunchRows` takes a `SendWorktreeStep`.

- [ ] **Step 1: Report worktree steps through the progress sink**

`LandingWorktreePort` already runs the worktree after the journal write (Task 6). Replace the `chatCubit.beginWorktreeLaunch` / `completeWorktreeLaunch` / `failWorktreeLaunch` calls in its `onStatus` with `report`:

```dart
final worktree = LandingWorktreePort((report) async {
  if (autoWorktree == null && !autoCreateWorktree) return true;
  final capturedWorktree = worktreeCubit;
  final capturedPlan = autoWorktree;
  return runAutoWorktreeBeforeLaunch(
    enabled: true,
    plan: autoWorktree,
    fallbackDirectory: workingDirectory,
    add: (plan) {
      final service = git;
      if (service == null) {
        return Future.value(
          const WorktreeAddLog(
            ok: false,
            log: 'git executable not found on PATH',
          ),
        );
      }
      return service.addLogged(
        plan.mainRepoPath,
        plan.worktreePath,
        branch: plan.branch,
        baseRef: plan.baseOid,
      );
    },
    onStatus: (phase, log) => report(
      SendWorktreeStep(
        phase: switch (phase) {
          WorktreeLaunchPhase.creating => SendWorktreePhase.creating,
          WorktreeLaunchPhase.created => SendWorktreePhase.created,
          WorktreeLaunchPhase.failed => SendWorktreePhase.failed,
        },
        log: log,
      ),
    ),
    cancelled: () => false,
    onCreated: capturedWorktree == null || capturedPlan == null
        ? null
        : () async {
            await capturedWorktree.load(
              capturedPlan.mainRepoPath,
              force: true,
            );
            capturedWorktree.setCurrentWorktree(capturedPlan.worktreePath);
          },
  );
});
```

Keep the null-`git` fallback and `onCreated` refresh from Task 6.

- [ ] **Step 2: Delete `worktreeLaunches`**

Remove the map from `ChatState`, `copyWith`, `props`, and the three mutators from `ChatCubit`. Delete `WorktreeLaunchStatus` usage in `session_chat_message_area.dart` and `session_history_review_messages.dart`.

Also delete the now-dead worktree branches of `resolveSessionLiveStatus` (`liveChrome`, `worktreeLaunch`, `worktreeTaskLaunching` collapse to the non-worktree cases) and drop those two parameters from `SessionHistoryThread` / `SessionHistoryReviewMessages` and their harness. The transaction resolver (`resolveSendStatus`) now owns every worktree-footer case. Update the three worktree tests in `session_history_review_messages_test.dart` to drive `SendState(transactions: [worktreeTx(...)])` instead of `worktreeLaunch:`.

- [ ] **Step 3: Render the step from the transaction**

In `session_history_thread.dart`, replace the `worktreeLaunch` parameter with:

```dart
final step = widget.sends.head?.worktree;
if (step != null && step.phase != SendWorktreePhase.none) {
  overlays.add(
    TranscriptOverlay(
      entry: BlockEntry(
        id: 'send-worktree',
        kind: kTranscriptWorktreeStepKind,
        payload: step,
      ),
      anchor: const TranscriptTailAnchor(),
      order: 20,
    ),
  );
}
```

`WorktreeLaunchRows` takes `SendWorktreeStep` and maps `SendWorktreePhase` to the two existing copy keys; the block registry cast becomes `entry.payload as SendWorktreeStep`.

- [ ] **Step 4: Run tests**

Run: `cd client && dart run tool/run_tests.dart test/pages/chat test/pages/home_workspace/workspace`

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add -A client/lib client/test
git commit -m "refactor(send): fold worktree progress into the transaction"
```

---

### Task 10: Fold mailbox queued into the transaction

**Files:**
- Modify: `client/lib/pages/chat/history_mailbox_queued_strip.dart`
- Modify: `client/lib/pages/chat/session_chat_view.dart`
- Modify: `client/lib/pages/chat/session_chat_compose_section.dart`
- Test: `client/test/pages/chat/history_mailbox_queued_strip_test.dart`

**Interfaces:**
- Consumes: transactions with `channel == mailbox` and `phase == accepted`.
- Produces: `HistoryMailboxQueuedStrip({required List<SendTransaction> mails, required void Function(String id) onDismiss})`.

- [ ] **Step 1: Replace the stream with a list**

`HistoryMailboxQueuedStrip` becomes stateless:

```dart
class HistoryMailboxQueuedStrip extends StatelessWidget {
  const HistoryMailboxQueuedStrip({
    required this.mails,
    required this.onDismiss,
    super.key,
  });
  final List<SendTransaction> mails;
  final void Function(String id) onDismiss;

  @override
  Widget build(BuildContext context) {
    if (mails.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final tx in mails)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Material(
              color: Theme.of(context).colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(8),
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.outgoing_mail, size: 18),
                title: Text(tx.intent.text, maxLines: 2),
                trailing: IconButton(
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () => onDismiss(tx.id),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
```

- [ ] **Step 2: Feed it from the pod**

In `session_chat_view.dart`, delete `_mailboxQueued`, `_mailboxQueuedSeats`, `_mailboxQueuedClearToken`, the event handler, and the compose-section `stream` args. Compute:

```dart
final sends = chat.podFor(widget.session.sessionId)?.sends ?? const SendState();
final queuedMails = [
  for (final tx in sends.transactions)
    if (tx.channel == SendChannelKind.mailbox && tx.phase == SendPhase.accepted) tx,
];
```

(`session_chat_view` reads the pod through `chat.podFor`; the compose section must rebuild on pod changes — it already sits under `wrapPodDependentBody`.)

Pass to the strip. `onDismiss` calls `chat.dismissSend(sessionId, id)`.

Mailbox `landed` detection: in `sendTransactionLanded`, mailbox rows already fall through to the seat's loaded-messages text check, and the pipeline's probe removes the row once it lands; the existing poll consumption in `HistoryMailboxQueuedStrip` is removed. Until Task 11 creates mailbox transactions, the strip is empty.

- [ ] **Step 3: Run tests**

Run: `cd client && dart run tool/run_tests.dart test/pages/chat/history_mailbox_queued_strip_test.dart test/pages/chat/session_chat_view_acp_test.dart`

Expected: PASS.

- [ ] **Step 4: Commit**

```bash
git add -A client/lib client/test
git commit -m "refactor(send): fold mailbox queued rows into the transaction"
```

---

### Task 11: Route history compose, selection, and edit sends

**Files:**
- Modify: `client/lib/pages/chat/session_chat_view.dart` (`_deliverComposeMessage`, `_submitCompose`)
- Modify: `client/lib/pages/chat/session_chat_compose_section.dart` (mailbox strip filter)
- Modify: `client/lib/services/selection_ai/selection_ask_ai.dart` (origin)
- Test: `client/test/pages/chat/session_chat_continue_seat_test.dart`

**Interfaces:**
- Consumes: Task 6 `beginSend`, Task 8 `_historySendPorts`.
- Produces: the history compose creates a transaction; the ACP prompt carries `clientTurnId`; selection sends origin `selection`; edit-resends origin `edit`.

- [ ] **Step 1: Use the shared history ports**

`_historySendPorts({String? replacesMessageId})` already exists (Task 8). Use it for compose sends; add the missing `replacesMessageId` pass-through:

```dart
SendPorts _historySendPorts({
  String? replacesMessageId,
  bool mailbox = false,
}) {
  final chat = context.read<ChatCubit>();
  return SendPorts(
    session: const _RecoveredSendSessionPort(),
    channel: mailbox
        ? MailboxSendChannel(
            (tx) => widget.onSubmit(tx.intent.text).then((r) => r.mailId),
          )
        : (_usesAcpTranscript && widget.acpRuntime != null)
        ? AcpSendChannel(
            (tx) =>
                widget.acpRuntime?.sendPrompt(
                  tx.intent.text,
                  clientTurnId: tx.id,
                ) ??
                false,
          )
        : PtySendChannel(
            (tx) async => (await widget.onSubmit(tx.intent.text)).ok,
          ),
    transcript: SendTranscriptProbe(
      hasLanded: (tx) => sendTransactionLanded(
        chat,
        widget.session,
        widget.selectedMemberId,
        tx,
      ),
    ),
  );
}
```

`widget.onSubmit` already connects on demand and routes ACP vs PTY vs mailbox, so the session port stays a no-op; the ACP-with-attached-runtime path delivers directly with `clientTurnId`.

- [ ] **Step 2: History compose**

Replace `seat.enqueuePendingUser` / `persistPendingUser` / `_submitLock.run(() => widget.onSubmit(text))` with `beginSend` + `awaitSendSettled`. Preserve these behaviors exactly:
- Permission-attention gate and the null-seat failure stay before `beginSend`.
- `_historyContinueInFlight = true` and `_submitBusy.value = true` on the tap frame; clear both when the transaction settles (`awaitSendSettled(...).whenComplete`), not when `beginSend` returns.
- Clear the compose draft on the tap frame (`_discardComposeDraftForSubmit`), keep `_suppressComposeDraftPersistence` semantics.
- ACP refusal: if `sendPrompt` returns false while the runtime latched a turn, `chat.followUpQueue.enqueue(...)` + `_notifyFollowUpMemberWorking(chat)`; otherwise the transaction fails.
- `retryRecord` → `replacesMessageId`; clear the failed record only after the transaction settles non-failed.
- Mailbox: the channel hint is a peek. Use `MailboxSendChannel((tx) => widget.onSubmit(tx.intent.text).then((r) => r.mailId))` and `PtySendChannel` for the PTY peek; after delivery, the transaction's `mailId` (not its channel) marks it a queued mail.
- Keep `_startLiveRefresh()` after a non-failed settle.

Return `HistoryContinueSubmitResult.ok` when the transaction settles non-failed, `failed` otherwise (the widget can await the phase).

- [ ] **Step 3: Mailbox strip filter**

In `session_chat_compose_section.dart`, filter queued mails by `tx.mailId != null && tx.phase == SendPhase.accepted` instead of `tx.channel == SendChannelKind.mailbox` — a PTY-peeked send can still resolve to mailbox.

- [ ] **Step 4: Selection and edit**

`selection_ask_ai.dart` already calls `submitWorkspaceLandingMessage`; add an optional `origin` parameter (default `landing`) and pass `SendOrigin.selection`. Edit-resend is Task 11d; it does not route through the compose here.

- [ ] **Step 5: Run tests**

Run: `cd client && dart run tool/run_tests.dart test/pages/chat/session_chat_continue_seat_test.dart test/pages/chat test/services/selection_ai`

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add -A client/lib client/test
git commit -m "refactor(send): route history compose and selection through beginSend"
```

---

### Task 11c: Route automation delivery through the transaction

**Files:**
- Modify: `client/lib/services/automation/automation_prompt_delivery.dart`
- Test: `client/test/services/automation/automation_prompt_delivery_test.dart`

**Interfaces:**
- Consumes: `beginSend`, `awaitSendSettled`, `AcpSendChannel`, `PtySendChannel`.
- Produces: headless automation sends are transactions; no Chat page required.

- [ ] **Step 1: Replace `deliverSeatPrompt`**

```dart
final tx = chat.beginSend(
  SendIntent(
    workspaceId: session.workspaceId,
    sessionId: session.sessionId,
    memberId: memberId,
    text: message,
    origin: SendOrigin.automation,
    channelHint: seatUsesAcp(session, memberId)
        ? SendChannelKind.acp
        : SendChannelKind.pty,
  ),
  SendPorts(
    session: _AutomationSendSessionPort(
      activateAcp: activateAcp,
      readiness: acpReadiness,
    ),
    channel: seatUsesAcp(session, memberId)
        ? AcpSendChannel((tx) {
            final send = acpSend();
            return send?.call(tx.intent.text, clientTurnId: tx.id) ?? false;
          })
        : PtySendChannel((tx) => ptySubmit(
            session.sessionId,
            memberId,
            tx.intent.text,
          ).then((v) => (v ?? '').isNotEmpty)),
    transcript: SendTranscriptProbe(hasLanded: (_) async => true),
  ),
);
final phase = await chat.awaitSendSettled(session.sessionId, tx.id);
return phase == SendPhase.failed
    ? AutomationDeliveryOutcome.failed('send_failed')
    : const AutomationDeliveryOutcome.delivered();
```

`_AutomationSendSessionPort.ensureConnected` waits for `acpReadiness()` to become `ready` (reuse the existing `_awaitReadiness` body). Map `SendFailureCode.connect` to `acp_activation_failed`, `delivery` to `acp_prompt_rejected` / `pty_submit_failed`.

- [ ] **Step 2: Test and commit**

Run: `cd client && dart run tool/run_tests.dart test/services/automation`

```bash
git add -A client/lib client/test
git commit -m "refactor(send): route automation delivery through beginSend"
```

---

### Task 11b: Route the team-generation first delivery through the transaction

The spec's entry table requires generation's first delivery to join the transaction at `beforeRuntime`; Task 9 had to replace its legacy worktree `onStatus` with a no-op, so this task restores the worktree row and the delivery outcome on the builder session's transaction.

**Files:**
- Modify: `client/lib/pages/home_workspace/workspace/workspace_landing_generation_submit.dart`
- Test: `client/test/pages/home_workspace/workspace/workspace_landing_generation_submit_test.dart`

**Interfaces:**
- Consumes: `ChatCubit.beginSend`, `LandingWorktreePort`, `SendTranscriptProbe`, `sendTransactionLanded`.
- Produces: `beforeRuntime` creates the builder session's transaction before the runtime starts; the worktree row renders from it.

- [ ] **Step 1: Create the transaction in `beforeRuntime`**

`beforeRuntime(builderSessionId)` already runs after the builder session exists and before the runtime starts. Replace the `withCancellableOperatorDelivery` + legacy `onStatus` body with:

```dart
beforeRuntime = (builderSessionId) async {
  paintedSessionId = builderSessionId;
  final tx = chatCubit.beginSend(
    SendIntent(
      workspaceId: workspace.workspaceId,
      sessionId: builderSessionId,
      memberId: builderSessionId,
      text: trimmed,
      origin: SendOrigin.landing,
      channelHint: session.protocol == AgentProtocol.acp
          ? SendChannelKind.acp
          : SendChannelKind.pty,
      workingDirectory: autoWorktree?.worktreePath ?? workingDirectory ?? '',
      autoWorktree: autoWorktree,
    ),
    SendPorts(
      session: _ExistingBuilderSessionPort(chatCubit, builderSessionId),
      worktree: LandingWorktreePort((report) async {
        // ...runAutoWorktreeBeforeLaunch with the same null-git fallback and
        // onCreated refresh as the landing path, reporting through `report`...
        return gate;
      }),
      channel: _DeferredBuilderChannel(...),
      transcript: SendTranscriptProbe(
        hasLanded: (tx) => sendTransactionLanded(chatCubit, session, builderSessionId, tx),
      ),
    ),
  );
  // The runtime must not start before the worktree step finished; the
  // delivery itself runs in the pipeline once the runtime is attached.
  return _awaitWorktreeGate(tx, chatCubit);
};
```

`_ExistingBuilderSessionPort.ensureSession` is a no-op; `ensureConnected` waits for `chatCubit.memberMaterializer.ensureMemberInputReady(builderSessionId, builderSessionId, directToPty: true)`.
`_DeferredBuilderChannel` waits for the runtime callback the generation flow registers (ACP `sendPrompt(clientTurnId: tx.id)` or the PTY deliver helper), then returns the accepted result.

- [ ] **Step 2: Test**

Assert a generation run with `autoCreateWorktree` creates a `submitted` transaction on the builder session, reports `creating`/`created` through it, and the builder session footer shows the worktree row instead of a silent no-op.

- [ ] **Step 3: Run and commit**

Run: `cd client && dart run tool/run_tests.dart test/pages/home_workspace/workspace/workspace_landing_generation_submit_test.dart test/pages/chat/session_send_worktree_test.dart`

```bash
git add -A client/lib client/test
git commit -m "refactor(send): route generation's first delivery through the transaction"
```

---

### Task 11d: Follow-up drain and edit-resend create transactions

The entry table also requires the follow-up drainer and edit-resend to create transactions. They run below the widget layer, so they build their own ports.

**Files:**
- Modify: `client/lib/cubits/chat_cubit.dart` (`_deliverFollowUpAtSeat`)
- Modify: `client/lib/cubits/session/seat_edit_coordinator.dart` (edit-resend delivery)
- Test: `client/test/cubits/chat_cubit_follow_up_test.dart`

- [ ] **Step 1: Follow-up drain**

`_deliverFollowUpAtSeat(seatKey, content)` resolves the session/member and calls `beginSend(origin: history)` with cubit-level ports:
- session: ensures the member's input is ready (`memberMaterializer.ensureMemberInputReady`);
- channel: ACP `sendPrompt(content, clientTurnId: tx.id)` when the seat uses ACP, else the PTY deliver helper;
- transcript: `sendTransactionLanded`.
Await `awaitSendAccepted` and return `HistoryContinueSubmitResult` from the phase.

- [ ] **Step 2: Edit-resend**

`SeatEditCoordinator.submit` keeps its optimistic edit UI but the resend itself calls `beginSend(origin: edit, replacesMessageId: messageId)` with the same ports; the coordinator's `busy` derives from the transaction's phase instead of its own latch. A cancelled edit removes the row and reopens the editor.

- [ ] **Step 3: Test and commit**

Run: `cd client && dart run tool/run_tests.dart test/cubits/chat_cubit_follow_up_test.dart test/pages/chat`

```bash
git add -A client/lib client/test
git commit -m "refactor(send): route follow-up drain and edit-resend through beginSend"
```

---

---

### Task 12: Remove the seat pending bubble path

**Files:**
- Modify: `client/lib/cubits/ai_history_seat.dart`
- Modify: `client/lib/cubits/ai_history_cubit.dart`
- Modify: `client/lib/pages/chat/session_chat_view.dart`
- Delete: `client/lib/services/chat/conversation/history/failed_message_store.dart`
- Delete: `client/lib/models/failed_message_record.dart`
- Delete: `client/test/cubits/chat_cubit_pending_landing_prompt_test.dart`
- Delete: `client/test/services/chat/session/failed_message_store_test.dart`

**Interfaces:**
- Consumes: Tasks 7–11 (all entries now create transactions).
- Produces: `AiHistorySeat.beginAwaitingUserTurn()` (sets `awaitingAssistant` without a bubble) and `AiHistorySeat.clearAwaitingUserTurn()`.

Delete the journal-less legacy delivery branch in `_deliverComposeMessage` (the `tx == null` fallback using `enqueuePendingUser`/`retryPendingUser`/`markPendingFailed`); with this task the seat pending APIs no longer exist.

- [ ] **Step 1: Replace the seat pending calls**

The transaction owns the bubble now. Keep `_pendingQueue` only for the rewind/mailbox seed paths that still feed the seat, and add:

```dart
void beginAwaitingUserTurn() {
  if (isClosed) return;
  _sawWorkingWhileAwaiting = false;
  if (state.status == AiHistoryViewStatus.empty ||
      state.status == AiHistoryViewStatus.loading) {
    emit(state.copyWith(
      status: AiHistoryViewStatus.ready,
      awaitingAssistant: true,
    ));
    return;
  }
  emit(state.copyWith(awaitingAssistant: true));
}

void clearAwaitingUserTurn() {
  if (isClosed) return;
  if (!state.awaitingAssistant) return;
  emit(state.copyWith(awaitingAssistant: false));
}
```

Delete `ChatCubit.persistHistoryPending`, `retryHistoryPending`, `markHistoryPendingFailed`, and `seedHistoryPending`; the transaction store takes over.

- [ ] **Step 2: Delete the failed-message machinery**

Delete the two files above and all imports. Replace:
- `SessionChatView._failedMessageStore`, `_loadFailedMessage`, `_retryFailedMessage` → `_retrySend(id)`.
- `SessionHistoryReviewMessages.pendingDeliveryStatuses` / `onRetryFailedMessage` → `onRetrySend`.
- `SessionHistoryThread.pendingDeliveryStatuses` / `onRetryFailedMessage` → `onRetrySend`.

- [ ] **Step 3: Update tests**

Delete the pending-landing and failed-message tests. Rewrite `session_chat_view_failed_message_test.dart` to drive a failed `SendTransaction` and assert the retry bubble.

- [ ] **Step 4: Run the affected suites**

Run: `cd client && dart run tool/run_tests.dart test/pages/chat test/cubits/ai_history_seat_no_blank_test.dart test/cubits/chat`

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add -A client/lib client/test
git commit -m "refactor(send): remove the seat pending bubble path"
```

---

### Task 13: First-load unknown is not empty

**Files:**
- Modify: `client/lib/cubits/ai_history_seat.dart`
- Modify: `client/lib/cubits/ai_history_state.dart`
- Modify: `client/lib/pages/chat/session_history_review_messages.dart`
- Modify: `client/lib/pages/chat/session_chat_view.dart`
- Test: `client/test/pages/chat/session_history_review_messages_test.dart` (add a case)

**Interfaces:**
- Produces: `AiHistoryState.hasLoadedOnce` (bool), set true at the end of the first successful `load`; `SessionHistoryReviewMessages.historyLoadDeferred` (bool, default false).

- [ ] **Step 1: Write the failing test**

Append to `client/test/pages/chat/session_history_review_messages_test.dart`:

```dart
testWidgets('a hot seat that has never loaded shows loading, not empty', (
  tester,
) async {
  final runtime = ExternalStoreAiThreadRuntime();
  await tester.pumpWidget(
    _harness(
      state: const AiHistoryState(
        status: AiHistoryViewStatus.empty,
        hasLoadedOnce: false,
      ),
      runtime: runtime,
    ),
  );
  await tester.pump();

  expect(find.text('正在加载历史…'), findsOneWidget);
  expect(find.text('该成员暂无历史消息。'), findsNothing);
});
```

- [ ] **Step 2: Implement**

Add `hasLoadedOnce` to `AiHistoryState` (default false, copyWith, props). Set it in `AiHistorySeat.load` after the first result, success or empty. In `SessionHistoryReviewMessages._paneStatus`, map `empty && !hasLoadedOnce && !historyLoadDeferred` to `loading`. In `session_chat_view.dart`, pass `historyLoadDeferred: !widget.routeActive && !_isMemberRunning` from the seat's hot check.

- [ ] **Step 3: Run tests**

Run: `cd client && dart run tool/run_tests.dart test/pages/chat/session_history_review_messages_test.dart`

Expected: PASS.

- [ ] **Step 4: Commit**

```bash
git add -A client/lib client/test
git commit -m "fix(history): treat unloaded as loading, not empty"
```

---

### Task 14: Remove the old state and run the full suite

**Files:**
- Modify: `client/lib/cubits/chat_state.dart` (delete `pendingLandingPrompts`)
- Modify: `client/lib/cubits/chat_cubit.dart` (delete `beginPendingLandingPrompt` / `clearPendingLandingPrompt`)
- Modify: `client/lib/pages/chat/session_chat_view.dart` (delete `_historyContinueInFlight` UI use, `_composeTurnStarting` reads head send)
- Modify: `client/lib/pages/chat/session_chat_compose_section.dart`
- Delete: `client/lib/pages/chat/session_history_live_chrome.dart` if unused after the resolver
- Test: all affected suites

- [ ] **Step 1: Delete the old API**

Remove `pendingLandingPrompts`, `beginPendingLandingPrompt`, `clearPendingLandingPrompt`, `onSeedHistoryPending` / `onCancelSeedHistoryPending`, and any remaining `FailedMessageStore` references. Replace `_composeTurnStarting` with:

```dart
bool _composeTurnStarting(ChatCubit chat) {
  if (_userStoppedTurn.value) return false;
  if (chat.isMemberWorking(widget.session.sessionId, _shellMemberId)) return false;
  final head = context
      .read<ChatCubit>()
      .podRuntime(widget.session.sessionId)
      ?.sendStore
      ?.state
      .head;
  return head != null &&
      head.phase != SendPhase.failed &&
      head.phase != SendPhase.landed &&
      head.phase != SendPhase.cancelled;
}
```

- [ ] **Step 2: Scan for dead references**

Run: `cd client && flutter analyze`

Expected: no unused imports/fields; fix any leftovers (`pendingLandingPrompts`, `FailedMessageRecord`, `worktreeLaunches`, `pendingUserText`, `suppressEmptyPane`, `pendingDeliveryStatuses`).

- [ ] **Step 3: Run the focused suites**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/send test/pages/chat test/pages/home_workspace/workspace test/services/automation`

Expected: PASS.

- [ ] **Step 4: Run the full suite**

Run: `cd client && dart run tool/run_tests.dart` (background)

Expected: PASS. This is the only full-suite run of the plan.

- [ ] **Step 5: Commit**

```bash
git add -A client
git commit -m "refactor(send): remove the parallel send state"
```

---

## Self-Review Checklist

- Spec §核心模型 → Task 1.
- Spec §持久化 → Task 2, Task 8.
- Spec §归属 → Task 3, Task 6.
- Spec §发送管线 → Task 4, Task 5.
- Spec §UI 投影 + 首帧 → Task 7.
- Spec §失败/取消/恢复 → Task 8.
- Spec §删除清单 → Tasks 9–14.
- Spec §worktree / mailbox → Tasks 9–10.
- Spec §入口统一 → Task 11.
- Spec §首次加载未知态 → Task 13.
- Every task ends with a test command and a commit.
