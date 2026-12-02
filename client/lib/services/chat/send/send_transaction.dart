import 'package:equatable/equatable.dart';
import 'package:teampilot/models/app_session.dart';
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

  bool get isVisible => this != SendPhase.landed && this != SendPhase.cancelled;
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

  List<SendAttachment> get attachments => intent.attachments;

  SendTransaction copyWith({
    SendPhase? phase,
    SendChannelKind? channel,
    List<SendAttachment>? attachments,
    SendWorktreeStep? worktree,
    DateTime? updatedAt,
    SendFailure? failure,
    bool clearFailure = false,
    String? mailId,
    bool clearMailId = false,
  }) => SendTransaction(
    id: id,
    intent: attachments == null ? intent : _intentWithAttachments(attachments),
    channel: channel ?? this.channel,
    phase: phase ?? this.phase,
    worktree: worktree ?? this.worktree,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    failure: clearFailure ? null : (failure ?? this.failure),
    mailId: clearMailId ? null : (mailId ?? this.mailId),
  );

  SendIntent _intentWithAttachments(List<SendAttachment> next) => SendIntent(
    workspaceId: intent.workspaceId,
    sessionId: intent.sessionId,
    memberId: intent.memberId,
    text: intent.text,
    attachments: next,
    origin: intent.origin,
    channelHint: intent.channelHint,
    workingDirectory: intent.workingDirectory,
    autoWorktree: intent.autoWorktree,
    purpose: intent.purpose,
    workflowId: intent.workflowId,
    replacesMessageId: intent.replacesMessageId,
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
