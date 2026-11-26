import 'dart:typed_data';

import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'event_envelope.dart';

/// Typed metadata for a stored journal object.
final class EventStorageStat with Equatable {
  const EventStorageStat({
    required this.exists,
    required this.isFile,
    required this.isDirectory,
    this.size = 0,
  });

  final bool exists;
  final bool isFile;
  final bool isDirectory;
  final int size;

  @override
  List<Object?> get props => [exists, isFile, isDirectory, size];
}

/// One immediate child returned by [EventStorage.list].
final class EventStorageEntry with Equatable {
  const EventStorageEntry({required this.path, required this.stat});

  final String path;
  final EventStorageStat stat;

  @override
  List<Object?> get props => [path, stat];
}

/// Byte storage used by durable event journals, without host filesystem types.
abstract interface class EventStorage {
  Future<void> appendBytes(String path, List<int> bytes);

  /// Returns null only when [path] does not exist. A range beyond EOF is empty.
  Future<Uint8List?> readRange(String path, int start, int length);

  Future<void> truncate(String path, int length);

  Future<EventStorageStat> stat(String path);

  Future<void> ensureDirectory(String path);

  Future<List<EventStorageEntry>> list(String path);
}

/// Append-only typed journal. A successful append must be replayable.
abstract interface class RuntimeEventJournal implements AgentCapability {
  Future<EventEnvelope> append(EventDraft draft);

  Stream<EventEnvelope> replay(EventSeatRef seat, {int afterSequence = 0});

  Future<List<EventSeatRef>> seatsForSession(String sessionId);
}

/// Live typed envelopes. Replay and live consumers use the same value type.
abstract interface class EventPublisher {
  Stream<EventEnvelope> get events;

  void publish(EventEnvelope envelope);

  Future<void> close();
}

/// Deduplicates native ids and persists before publishing each accepted draft.
abstract interface class RuntimeEventIngress implements AgentCapability {
  Future<EventEnvelope> ingest(EventDraft draft);

  Future<void> close();
}
