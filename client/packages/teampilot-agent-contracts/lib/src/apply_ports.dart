import 'apply_plan.dart';
import 'path_convention.dart';

/// Read-only projection of a host stat result.
///
/// This is the *one* stat shape in the codebase: the host's own stat type
/// (`FsStat`) implements it, so reading a stat never copies fields, and agent
/// side code never has to translate between two stat interfaces.
abstract interface class AgentFileStat {
  bool get exists;
  bool get isFile;
  bool get isDirectory;
  int? get size;
  DateTime? get mtime;
}

/// Read-only projection of a host directory entry.
///
/// Implemented by the host's own entry type (`FsDirEntry`).
abstract interface class AgentDirEntry {
  String get name;
  bool get isDirectory;
}

/// The filesystem surface agent code, plan interpreters and host adapters share.
///
/// There is exactly one definition of this port. It lives in the contract
/// package because both sides of the boundary speak it: the Flutter host
/// implements it, and the plan/runtime packages consume it without pulling
/// Flutter in. A second, parallel declaration with the same name is precisely
/// the duplication this type exists to prevent — adapters that translate
/// between two such declarations only hide the seams (and their differing
/// semantics, e.g. atomic-write order) until they leak.
abstract interface class AgentFileSystem {
  /// How this filesystem addresses the bytes it owns.
  ///
  /// Required on purpose: this is the only authoritative source of addressing
  /// in the runtime. Plans, intents, and requests carry absolute roots but no
  /// convention, so a layer that needs one has to ask the filesystem instead of
  /// inferring it from the shape of a string. `pathContext` (the `path`
  /// package's view of the same fact) is derived from it — see
  /// `AgentFileSystemPaths`.
  PathAddressing get addressing;

  Future<AgentFileStat> stat(String path);

  Future<String?> readString(String path);

  /// Bytes of [path], or `null` when it does not exist.
  Future<List<int>?> readBytes(String path);

  /// Up to [length] bytes from [offset]. Null if missing. Shorter at EOF.
  Future<List<int>?> readBytesRange(String path, int offset, int length);

  Future<List<AgentDirEntry>> listDir(String path);

  /// Recursive listing; entry names are relative to [path].
  Future<List<AgentDirEntry>> listDirRecursive(String path);

  /// Creates [path] and any missing parents (no-op when it already exists).
  Future<void> ensureDir(String path);

  /// Atomically replaces [path] with [content].
  ///
  /// "Atomic" is the backend's promise, not the caller's algorithm: a local
  /// disk writes a temp file and renames it, while a staging manifest records
  /// one write so the remote replay stays a single operation.
  Future<void> atomicWrite(String path, String content);

  /// Deletes [path] and everything under it (no-op when absent).
  Future<void> removeRecursive(String path);
}

/// Filesystem operations that write, link or copy.
///
/// [AgentFileSystem] is the read surface every capability can rely on; this
/// wider port adds the operations that config writers and cache mirrors need.
/// The host `Filesystem` implements it directly, so a host instance still *is*
/// the port implementation — a read-only fake keeps implementing only
/// [AgentFileSystem] and fails loudly where it cannot write.
abstract interface class AgentWritableFileSystem implements AgentFileSystem {
  /// Whether writes cross a network/exec hop instead of the local disk.
  bool get isRemote;

  Future<void> rename(String from, String to);

  Future<void> writeString(String path, String content);

  Future<void> writeBytes(String path, List<int> bytes);

  Future<void> appendBytes(String path, List<int> bytes);

  Future<void> appendString(String path, String content);

  Future<bool> createSymlink({
    required String target,
    required String linkPath,
  });

  /// Resolved target path when [linkPath] is a symlink; otherwise `null`.
  Future<String?> readSymlinkTarget(String linkPath);

  /// Canonical absolute path of [path] with all symlinks resolved, or `null`.
  Future<String?> resolveSymlink(String path);

  Future<void> copyTree({required String source, required String destination});

  Future<void> copyFile(String source, String destination);

  Future<String> createTempDir({String? prefix, String? parent});
}

/// Optional capability: a backend that can atomically write bytes natively.
///
/// Callers never depend on this type directly — `AgentFileSystemPlanOps`
/// features-detects it and otherwise falls back to `writeBytes` + `rename`.
/// Backends implement it when the generic fallback would be wrong or wasteful
/// (a staging manifest, for example, must record one write, not three).
abstract interface class AgentBytesAtomicWriter {
  /// Atomically replaces [path] with [bytes].
  ///
  /// [mode] is the POSIX permission bits the plan asked for. Backends without
  /// permission bits (Windows, a staging manifest) must accept and ignore it
  /// rather than fail: an executable bit is advisory, a failed config write is
  /// not.
  Future<void> atomicWriteBytes(String path, List<int> bytes, {int? mode});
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
