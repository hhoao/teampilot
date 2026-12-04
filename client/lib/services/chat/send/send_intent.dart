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

  SendIntent copyWith({
    String? workspaceId,
    String? sessionId,
    String? memberId,
    String? text,
    List<SendAttachment>? attachments,
    SendOrigin? origin,
    SendChannelKind? channelHint,
    String? workingDirectory,
    AutoWorktreePlan? autoWorktree,
    SessionPurpose? purpose,
    String? workflowId,
    String? replacesMessageId,
  }) => SendIntent(
    workspaceId: workspaceId ?? this.workspaceId,
    sessionId: sessionId ?? this.sessionId,
    memberId: memberId ?? this.memberId,
    text: text ?? this.text,
    attachments: attachments ?? this.attachments,
    origin: origin ?? this.origin,
    channelHint: channelHint ?? this.channelHint,
    workingDirectory: workingDirectory ?? this.workingDirectory,
    autoWorktree: autoWorktree ?? this.autoWorktree,
    purpose: purpose ?? this.purpose,
    workflowId: workflowId ?? this.workflowId,
    replacesMessageId: replacesMessageId ?? this.replacesMessageId,
  );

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
