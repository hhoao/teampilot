import 'dart:typed_data';

import 'apply_plan.dart';

abstract interface class AgentFileStat {
  bool get exists;
  bool get isFile;
  bool get isDirectory;
}

abstract interface class AgentFileSystem {
  Future<AgentFileStat> stat(String path);
  Future<Uint8List> readBytes(String path);
}

abstract interface class AgentCanonicalFileSystem implements AgentFileSystem {
  Future<String> canonicalPath(String path);
}

abstract interface class AgentWritableFileSystem
    implements AgentCanonicalFileSystem {
  Future<void> atomicWriteBytes(String path, List<int> bytes, {int? mode});
  Future<void> ensureDir(String path);
  Future<void> remove(String path, {required bool recursive});
  Future<void> rename(String source, String destination);

  /// Creates a symbolic link at [linkPath] pointing at [target].
  ///
  /// Returns false when the backend cannot create links; plan interpreters
  /// then fall back to [copyTree] where the operation allows it.
  Future<bool> createLink({required String target, required String linkPath});

  /// Recursively copies the directory [source] to [destination].
  Future<void> copyTree({
    required String source,
    required String destination,
    List<String> excludedSegments = const [],
  });

  Future<String?> readLink(String path);
}

abstract interface class ApplyJournalStore {
  Future<List<ApplyJournalEntry>> read(String key);
  Future<void> append(String key, ApplyJournalEntry entry);
  Future<T> runExclusive<T>(String key, Future<T> Function() action);
}

abstract interface class ArtifactStepRunner {
  Future<void> run({
    required String stepId,
    required String idempotencyKey,
    required Map<String, String> arguments,
    required Map<String, String> environment,
  });
}

abstract interface class RemotePlanEndpoint {
  Future<ApplyResult> execute({
    required String payload,
    required String rootIdentity,
  });
}

abstract interface class PlanApplier {
  Future<ApplyResult> apply(ApplyPlan plan);
}
