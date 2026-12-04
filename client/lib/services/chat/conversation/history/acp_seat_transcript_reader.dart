import 'package:ai_message_core/ai_message_core.dart';

import '../../../../models/app_session.dart';
import '../../../acp/acp_chat_transcript.dart';
import '../../../acp/acp_session_files.dart';
import '../../../storage/home_storage.dart';

/// Cheap identity of a transcript file: enough to tell "it moved" without
/// reading its bytes.
///
/// A history-only seat polls the transcript every two seconds. A multi-MB
/// session decodes in hundreds of milliseconds, so re-reading an unchanged file
/// on every tick freezes the UI isolate. Comparing this fingerprint costs one
/// `stat`.
class AcpTranscriptFingerprint {
  const AcpTranscriptFingerprint({required this.size, this.modified});

  final int size;
  final DateTime? modified;

  @override
  bool operator ==(Object other) =>
      other is AcpTranscriptFingerprint &&
      other.size == size &&
      other.modified == modified;

  @override
  int get hashCode => Object.hash(size, modified);

  @override
  String toString() => 'size=$size mtime=$modified';
}

/// A decoded snapshot plus the fingerprint of the file state it was read from.
///
/// [fingerprint] is taken *before* the read, so a write that lands mid-read
/// makes the next probe differ and forces a re-read instead of caching stale
/// content.
class AcpSeatTranscriptSnapshot {
  const AcpSeatTranscriptSnapshot({
    required this.messages,
    required this.fingerprint,
  });

  final List<AiMessage> messages;
  final AcpTranscriptFingerprint? fingerprint;
}

/// Reads one seat's app-owned ACP transcript snapshot **without attaching the
/// ACP runtime** (no adapter process, no `session/load`).
///
/// A terminal-less ACP session's chat transcript is written by
/// [AcpChatTranscriptWriter] on every commit. Opening an existing session in
/// history-only mode (the default: "start the terminal when opening an
/// existing session" off) must paint that snapshot — otherwise the history
/// seat has nothing to show and stays on the full-pane loading state forever.
///
/// Returns an empty snapshot when the seat has no transcript yet (a session
/// that was created but never prompted, or a reclaimed runtime that had not
/// committed).
class AcpSeatTranscriptReader {
  AcpSeatTranscriptReader({required HomeStorage storage}) : _storage = storage;

  final HomeStorage _storage;

  /// Absolute path of the seat's transcript file.
  String pathFor({
    required AppSession session,
    required String memberId,
    required bool personal,
  }) {
    final layout = _storage.context.layout;
    return layout.pathContext.join(
      layout.workspace.sessionRuntimeDir(
        session.workspaceId,
        session.sessionId,
      ),
      acpTranscriptFileName(
        memberId: personal ? null : memberId,
        personal: personal,
      ),
    );
  }

  /// One `stat` instead of a full read + decode. Null when there is no file.
  Future<AcpTranscriptFingerprint?> fingerprint({
    required AppSession session,
    required String memberId,
    required bool personal,
  }) async {
    final stat = await _storage.fs.stat(
      pathFor(session: session, memberId: memberId, personal: personal),
    );
    if (!stat.exists) return null;
    return AcpTranscriptFingerprint(size: stat.size ?? 0, modified: stat.mtime);
  }

  Future<AcpSeatTranscriptSnapshot> load({
    required AppSession session,
    required String memberId,
    required bool personal,
  }) async {
    final path = pathFor(
      session: session,
      memberId: memberId,
      personal: personal,
    );
    // Stat before read: a write during the read must not be recorded as the
    // fingerprint of the bytes we decoded. A stat failure is not fatal — the
    // read below still reports the real error.
    AcpTranscriptFingerprint? fingerprint;
    try {
      final stat = await _storage.fs.stat(path);
      if (stat.exists) {
        fingerprint = AcpTranscriptFingerprint(
          size: stat.size ?? 0,
          modified: stat.mtime,
        );
      }
    } on Object {
      fingerprint = null;
    }
    final messages = await AcpChatTranscriptWriter(
      fs: _storage.fs,
      path: path,
    ).loadMessages();
    return AcpSeatTranscriptSnapshot(
      messages: messages,
      fingerprint: fingerprint,
    );
  }
}
