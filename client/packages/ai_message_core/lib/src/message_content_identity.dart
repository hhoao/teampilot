import 'dart:convert';

import 'message.dart';
import 'subagent_attachment.dart';
import 'tool_edit_hunk.dart';

/// Per-instance part fingerprints.
///
/// Parts are immutable value objects — mutation goes through `copyWith`, which
/// allocates a new instance — so a digest computed once for a part instance
/// stays valid. This keeps identity cheap for the live tip, which can hold
/// hundreds of parts and megabytes of tool output: unchanged parts hit the
/// cache instead of re-serialising their payload.
final Expando<String> _partDigestCache = Expando<String>('aiMessagePartDigest');

/// Per-instance edit hunk fingerprints.
///
/// Hunks are immutable and `copyWith` allocates a fresh part, so the digest of
/// one hunk instance is stable and can be memoised the same way as parts.
final Expando<String> _editHunkDigestCache = Expando<String>(
  'aiEditHunkDigest',
);

/// Length + hash of a payload string.
///
/// `String.hashCode` is cached on the string instance by the VM, so unchanged
/// payloads cost nothing after the first call and only the freshly built
/// streaming string is hashed.
String _payloadDigest(String? text) =>
    text == null ? '-' : '${text.length}:${text.hashCode}';

/// Stable fingerprint of an [AiMessage] for reuse / selective rebuild.
///
/// Includes id, role, status, and part payloads. Two messages with the same
/// identity may safely share one instance across softReload snapshots.
///
/// The result is a fixed-size digest, never the payload itself: hosts recompute
/// it on every streaming chunk (see `ExternalStoreAiThreadRuntime.setMessages`),
/// so embedding text/tool output would make each chunk O(turn size).
///
/// Memoised per instance: [AiMessage] is immutable (final fields, `copyWith`
/// allocates a new instance) and its parts are treated as deep-immutable, so a
/// digest computed once stays valid. Unchanged messages are asked for their
/// identity repeatedly (merge, turn identity, list equality); this turns those
/// repeats into a map lookup. The streaming tip is a fresh instance each token,
/// so it still pays one build — but no longer one per call site.
final Expando<String> _messageIdentityCache = Expando<String>(
  'aiMessageContentIdentity',
);

String messageContentIdentity(AiMessage m) {
  final cached = _messageIdentityCache[m];
  if (cached != null) return cached;
  final buf = StringBuffer(
    '${m.id}|${m.role.name}|${m.status.name}|${m.deliveryChannel ?? ''}',
  );
  for (final p in m.parts) {
    buf.write('|');
    buf.write(_partDigest(p));
  }
  final identity = buf.toString();
  _messageIdentityCache[m] = identity;
  return identity;
}

/// Content fingerprint for a single part.
///
/// Hosts re-parse a turn on every streamed chunk, so an unchanged part can come
/// back as a *new* instance. Renderers that cache per part must key on content,
/// not on instance identity, or they rebuild the whole turn each chunk.
///
/// Cached per instance: repeated calls for the same part are a map lookup.
String messagePartIdentity(AiMessagePart part) => _partDigest(part);

String _partDigest(AiMessagePart part) {
  final cached = _partDigestCache[part];
  if (cached != null) return cached;
  final digest = switch (part) {
    AiTextPart(:final text) => 't:${_payloadDigest(text)}',
    AiReasoningPart(:final text) => 'r:${_payloadDigest(text)}',
    AiCompactionPart(
      :final compactionId,
      :final status,
      :final summary,
      :final error,
    ) =>
      'k:$compactionId:${status.name}:${_payloadDigest(summary)}:'
          '${_payloadDigest(error)}',
    AiToolCallPart(
      :final toolCallId,
      :final toolName,
      :final args,
      :final argsText,
      :final status,
      :final isError,
      :final result,
      :final locations,
      :final editHunk,
      :final editHunks,
    ) =>
      'c:$toolCallId:$toolName:${_payloadDigest(argsText)}:${_argsDigest(args)}:'
          '${status.name}:$isError:${_payloadDigest(_toolResultText(result))}:'
          '${_locationsDigest(locations)}:'
          '${_editHunksDigest(editHunk, editHunks)}',
  };
  _partDigestCache[part] = digest;
  return digest;
}

/// Fingerprint of the files a tool call touched, in wire order.
String _locationsDigest(List<AiToolLocation> locations) {
  if (locations.isEmpty) return '-';
  final buf = StringBuffer('${locations.length}');
  for (final location in locations) {
    buf
      ..write('#')
      ..write(location.path)
      ..write(':')
      ..write(location.line);
  }
  return buf.toString();
}

/// Fingerprint of every hunk a tool card renders, in order.
///
/// [hunks] wins when non-empty; otherwise the single [hunk] is digested, so a
/// part built before multi-file support keeps its digest.
String _editHunksDigest(AiEditHunk? hunk, List<AiEditHunk> hunks) {
  if (hunks.isEmpty) return _editHunkDigest(hunk);
  final buf = StringBuffer('${hunks.length}');
  for (final item in hunks) {
    buf
      ..write('#')
      ..write(_editHunkDigest(item));
  }
  return buf.toString();
}

/// Fingerprint of an edit hunk, including every line's kind and text.
///
/// The metadata alone (path / counts / start line) cannot distinguish two hunks
/// whose line bodies differ, so the encoded lines are folded in. Line text goes
/// through [_payloadDigest] to keep the digest fixed-size.
String _editHunkDigest(AiEditHunk? hunk) {
  if (hunk == null) return '-';
  final cached = _editHunkDigestCache[hunk];
  if (cached != null) return cached;
  final buf = StringBuffer(
    '${hunk.path}:${hunk.addedCount}:${hunk.removedCount}:${hunk.startLine}',
  );
  for (final line in hunk.lines) {
    buf
      ..write('|')
      ..write(line.kind.name)
      ..write(':')
      ..write(_payloadDigest(line.text));
  }
  final digest = buf.toString();
  _editHunkDigestCache[hunk] = digest;
  return digest;
}

String _argsDigest(Map<String, Object?>? args) {
  if (args == null || args.isEmpty) return '-';
  final json = jsonEncode(args);
  return '${json.length}:${json.hashCode}';
}

bool cheapStringEqual(String a, String b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  if (a.length <= 128) return a == b;
  return a.substring(0, 64) == b.substring(0, 64) &&
      a.substring(a.length - 64) == b.substring(b.length - 64);
}

String _toolResultText(Object? result) =>
    result is String ? result : (result?.toString() ?? '');

bool _toolCallsCheapEqual(AiToolCallPart a, AiToolCallPart b) {
  if (a.toolCallId != b.toolCallId ||
      a.toolName != b.toolName ||
      a.status != b.status ||
      a.isError != b.isError ||
      subagentAgentIdFromPart(a) != subagentAgentIdFromPart(b)) {
    return false;
  }
  final aArgsText = a.argsText ?? '';
  final bArgsText = b.argsText ?? '';
  if (a.argsText != null || b.argsText != null) {
    if (!cheapStringEqual(aArgsText, bArgsText)) return false;
  } else if ((a.args?.length ?? 0) != (b.args?.length ?? 0)) {
    return false;
  }
  final aHunks = a.effectiveEditHunks;
  final bHunks = b.effectiveEditHunks;
  if (aHunks.length != bHunks.length) return false;
  for (var i = 0; i < aHunks.length; i++) {
    if (_editHunkDigest(aHunks[i]) != _editHunkDigest(bHunks[i])) {
      return false;
    }
  }
  return cheapStringEqual(_toolResultText(a.result), _toolResultText(b.result));
}

bool messagesCheapEqual(AiMessage a, AiMessage b) {
  if (identical(a, b)) return true;
  if (a.id != b.id ||
      a.role != b.role ||
      a.status != b.status ||
      a.deliveryChannel != b.deliveryChannel ||
      a.parts.length != b.parts.length) {
    return false;
  }
  for (var i = 0; i < a.parts.length; i++) {
    final pa = a.parts[i];
    final pb = b.parts[i];
    if (pa.runtimeType != pb.runtimeType) return false;
    switch (pa) {
      case AiTextPart(:final text):
        if (!cheapStringEqual(text, (pb as AiTextPart).text)) return false;
      case AiReasoningPart(:final text):
        if (!cheapStringEqual(text, (pb as AiReasoningPart).text)) return false;
      case AiToolCallPart():
        if (!_toolCallsCheapEqual(pa, pb as AiToolCallPart)) return false;
      case AiCompactionPart(:final status, :final summary, :final error):
        final other = pb as AiCompactionPart;
        if (status != other.status ||
            !cheapStringEqual(summary, other.summary) ||
            !cheapStringEqual(error ?? '', other.error ?? '')) {
          return false;
        }
    }
  }
  return true;
}

/// True when [a] and [b] have the same length and per-index content identity.
bool sameMessageListContent(List<AiMessage> a, List<AiMessage> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (messageContentIdentity(a[i]) != messageContentIdentity(b[i])) {
      return false;
    }
  }
  return true;
}
