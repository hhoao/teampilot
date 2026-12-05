import 'dart:collection';
import 'dart:typed_data';

import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import '../apply_ports.dart';
import '../events/agent_event.dart';
import '../launch_target.dart';

enum HistoryEntryRole { system, user, assistant, tool }

/// One typed visible part of a history entry.
sealed class HistoryPart with Equatable {
  const HistoryPart();
}

final class HistoryTextPart extends HistoryPart {
  const HistoryTextPart(this.text);

  final String text;

  @override
  List<Object?> get props => [text];
}

final class HistoryToolPart extends HistoryPart {
  const HistoryToolPart({required this.tool, this.result});

  final ToolCallSnapshot tool;
  final String? result;

  @override
  List<Object?> get props => [tool, result];
}

/// Stable history record. Full and incremental decoding must produce equal ids.
final class HistoryEntry with Equatable {
  HistoryEntry({
    required this.id,
    required this.role,
    required Iterable<HistoryPart> parts,
    this.occurredAt,
    this.nativeEntryId,
  }) : parts = List.unmodifiable(parts),
       assert(id.isNotEmpty);

  final String id;
  final HistoryEntryRole role;
  final List<HistoryPart> parts;
  final DateTime? occurredAt;
  final String? nativeEntryId;

  @override
  List<Object?> get props => [id, role, parts, occurredAt, nativeEntryId];
}

/// Identity of the runtime/plane/revision/filesystem/root combination.
///
/// Callers construct one stable opaque value containing all of those identity
/// components; a bare session id is not sufficient to isolate history caches.
final class HistoryContext with Equatable {
  const HistoryContext({
    required this.sessionId,
    required this.agentId,
    required this.rootIdentity,
    this.memberId,
    this.nativeSession,
  }) : assert(sessionId != ''),
       assert(rootIdentity != '');

  final String sessionId;
  final String? memberId;
  final AgentId agentId;
  final NativeSessionHandle? nativeSession;
  final String rootIdentity;

  @override
  List<Object?> get props => [
    sessionId,
    memberId,
    agentId,
    nativeSession,
    rootIdentity,
  ];
}

enum TranscriptSourceKind { jsonl, sqlite, other }

/// Located native transcript. Source identity is independent of agent ids.
final class TranscriptSource with Equatable {
  const TranscriptSource({
    required this.id,
    required this.kind,
    this.path,
    this.nativeSession,
  }) : assert(id.length > 0);

  final String id;
  final TranscriptSourceKind kind;
  final String? path;
  final NativeSessionHandle? nativeSession;

  @override
  List<Object?> get props => [id, kind, path, nativeSession];
}

/// Complete decoded view at one source revision.
final class HistorySnapshot with Equatable {
  HistorySnapshot({
    required this.id,
    required this.context,
    required this.source,
    required this.revision,
    required Iterable<HistoryEntry> entries,
  }) : entries = List.unmodifiable(entries),
       assert(id.isNotEmpty),
       assert(revision.isNotEmpty);

  final String id;
  final HistoryContext context;
  final TranscriptSource source;
  final String revision;
  final List<HistoryEntry> entries;

  @override
  List<Object?> get props => [id, context, source, revision, entries];
}

/// Opaque page position tied to one immutable snapshot and source revision.
final class HistoryCursor with Equatable {
  const HistoryCursor({
    required this.context,
    required this.snapshotId,
    required this.source,
    required this.revision,
    required this.offset,
    this.anchor,
    this.limit = 50,
  }) : assert(offset >= 0),
       assert(limit > 0);

  final HistoryContext context;
  final String snapshotId;
  final TranscriptSource source;
  final String revision;
  final int offset;
  final String? anchor;
  final int limit;

  @override
  List<Object?> get props => [
    context,
    snapshotId,
    source,
    revision,
    offset,
    anchor,
    limit,
  ];
}

/// One page ordered from newest to oldest.
final class HistoryPage with Equatable {
  HistoryPage({
    required this.snapshotId,
    required this.hasMore,
    required Iterable<HistoryEntry> entries,
    this.nextCursor,
  }) : entries = List.unmodifiable(entries),
       assert(hasMore == (nextCursor != null));

  final String snapshotId;
  final bool hasMore;
  final List<HistoryEntry> entries;
  final HistoryCursor? nextCursor;

  @override
  List<Object?> get props => [snapshotId, hasMore, entries, nextCursor];
}

/// History lookup is independent from the seat's live event stream.
abstract interface class HistoryReader {
  Future<HistorySnapshot?> locate(HistoryContext context);

  Future<HistorySnapshot?> refresh(HistorySnapshot previous);

  Future<HistoryPage?> readPage(HistoryCursor cursor);

  Stream<HistorySnapshot> snapshots();

  Future<NativeSessionHandle?> resumeHandle(HistoryContext context);

  Future<void> close();
}

abstract interface class TranscriptLocator implements AgentCapability {
  Future<TranscriptSource?> locate({
    required HistoryContext context,
    required AgentFileSystem fs,
  });
}

/// Decodes bytes into typed history. Format knowledge stays behind this port.
abstract interface class TranscriptDecoder implements AgentCapability {
  Future<List<HistoryEntry>> decode({
    required HistoryContext context,
    required TranscriptSource source,
    required Uint8List bytes,
  });
}

/// Returns null when incremental decoding is unsafe and a full decode is needed.
abstract interface class IncrementalHistoryStrategy implements AgentCapability {
  Future<HistoryIncrementalResult?> refresh({
    required HistoryContext context,
    required TranscriptSource source,
    required HistorySnapshot previous,
    required Uint8List bytes,
  });
}

final class HistoryIncrementalResult with Equatable {
  factory HistoryIncrementalResult({
    required String revision,
    required Iterable<HistoryEntry> entries,
    required int consumedBytes,
  }) {
    if (revision.isEmpty) {
      throw ArgumentError.value(revision, 'revision', 'must not be empty');
    }
    if (consumedBytes < 0) {
      throw ArgumentError.value(
        consumedBytes,
        'consumedBytes',
        'must be non-negative',
      );
    }
    return HistoryIncrementalResult._(
      revision: revision,
      entries: List.unmodifiable(entries),
      consumedBytes: consumedBytes,
    );
  }

  const HistoryIncrementalResult._({
    required this.revision,
    required this.entries,
    required this.consumedBytes,
  });

  final String revision;
  final List<HistoryEntry> entries;
  final int consumedBytes;

  @override
  List<Object?> get props => [revision, entries, consumedBytes];
}

enum HistoryReadMode { full, page, incremental }

/// Runtime-owned worker selection data; no adapter-id switch is permitted.
final class HistoryWorkerSpec with Equatable {
  const HistoryWorkerSpec({
    required this.context,
    required this.source,
    required this.mode,
    this.cursor,
    this.previous,
    this.limit,
  }) : assert(
         mode != HistoryReadMode.page ||
             (cursor != null && limit != null && limit > 0),
       ),
       assert(mode != HistoryReadMode.incremental || previous != null);

  final HistoryContext context;
  final TranscriptSource source;
  final HistoryReadMode mode;
  final HistoryCursor? cursor;
  final HistorySnapshot? previous;
  final int? limit;

  @override
  List<Object?> get props => [context, source, mode, cursor, previous, limit];
}

/// Immutable bytes cross the worker boundary without exposing a filesystem.
final class HistoryWorkerRequest with Equatable {
  HistoryWorkerRequest({required this.spec, required List<int> bytes})
    : _bytes = Uint8List.fromList(bytes);

  final HistoryWorkerSpec spec;
  final Uint8List _bytes;

  List<int> get bytes => UnmodifiableListView(_bytes);

  @override
  List<Object?> get props => [spec, bytes];
}

sealed class HistoryWorkerResult with Equatable {
  const HistoryWorkerResult();
}

final class HistorySnapshotResult extends HistoryWorkerResult {
  const HistorySnapshotResult(this.snapshot);

  final HistorySnapshot snapshot;

  @override
  List<Object?> get props => [snapshot];
}

final class HistoryPageResult extends HistoryWorkerResult {
  const HistoryPageResult(this.page);

  final HistoryPage page;

  @override
  List<Object?> get props => [page];
}

final class HistoryEntriesResult extends HistoryWorkerResult {
  const HistoryEntriesResult(this.result);

  final HistoryIncrementalResult result;

  @override
  List<Object?> get props => [result];
}

abstract interface class HistoryWorker {
  Future<HistoryWorkerResult> run(HistoryWorkerRequest request);

  void cancel();

  Future<void> close();
}

/// Creates the appropriate worker from typed source/mode data.
abstract interface class HistoryWorkerFactory implements AgentCapability {
  HistoryWorker create(HistoryWorkerSpec spec);
}

enum ToolCallCategory { read, edit, write, execute, search, other }

/// Agent-owned interpretation of tool names and result correlation.
abstract interface class ToolCallSemantics implements AgentCapability {
  ToolCallCategory categorize(ToolCallSnapshot tool);

  bool isSideEffect(ToolCallSnapshot tool);

  String normalizeName(String name);
}
