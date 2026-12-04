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
