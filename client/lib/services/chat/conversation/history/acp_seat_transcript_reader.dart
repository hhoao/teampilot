import 'package:ai_message_core/ai_message_core.dart';

import '../../../../models/app_session.dart';
import '../../../acp/acp_chat_transcript.dart';
import '../../../acp/acp_session_files.dart';
import '../../../io/filesystem.dart';
import '../../../storage/home_storage.dart';

/// Reads one seat's app-owned ACP transcript snapshot **without attaching the
/// ACP runtime** (no adapter process, no `session/load`).
///
/// A terminal-less ACP session's chat transcript is written by
/// [AcpChatTranscriptWriter] on every commit. Opening an existing session in
/// history-only mode (the default: "start the terminal when opening an
/// existing session" off) must paint that snapshot — otherwise the history
/// seat has nothing to show and stays on the full-pane loading state forever.
///
/// Returns an empty list when the seat has no snapshot yet (a session that was
/// created but never prompted, or a reclaimed runtime that had not committed).
/// Whether [next] is the same file stamp (size + mtime) as [previous].
///
/// `false` whenever either stamp lacks a usable value, so an unusual
/// filesystem degrades to reading every poll rather than missing a turn.
bool sameAcpSnapshotStamp(FsStat next, FsStat? previous) {
  if (previous == null) return false;
  if (next.size != previous.size) return false;
  final nextMtime = next.mtime;
  final previousMtime = previous.mtime;
  if (nextMtime == null || previousMtime == null) return false;
  return nextMtime.isAtSameMomentAs(previousMtime);
}

class AcpSeatTranscriptReader {
  AcpSeatTranscriptReader({required HomeStorage storage}) : _storage = storage;

  final HomeStorage _storage;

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

  /// Snapshot stamp for the seat's transcript file.
  ///
  /// Pollers use it to skip the full read + JSON decode when the file has not
  /// changed; a large session's transcript costs about a second per read.
  Future<FsStat> stat({
    required AppSession session,
    required String memberId,
    required bool personal,
  }) =>
      _storage.fs.stat(
        pathFor(session: session, memberId: memberId, personal: personal),
      );

  Future<List<AiMessage>> load({
    required AppSession session,
    required String memberId,
    required bool personal,
  }) {
    final path = pathFor(
      session: session,
      memberId: memberId,
      personal: personal,
    );
    return AcpChatTranscriptWriter(fs: _storage.fs, path: path).loadMessages();
  }
}
