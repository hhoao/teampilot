import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/ports.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show PathAddressing;

/// Implements [Filesystem.addressing] from the plane's own [pathContext].
///
/// Every filesystem knows how it addresses bytes; nothing above it is allowed
/// to decide that for it. Mix this in instead of writing the getter per class.
mixin PathAddressingFromContext {
  p.Context get pathContext;

  PathAddressing get addressing => pathContext.style == p.Style.windows
      ? PathAddressing.windows
      : PathAddressing.posix;
}

enum FsEntityKind { file, directory, symlink, notFound }

class FsStat implements AgentFileStat, AgentSymlinkStat {
  const FsStat({required this.kind, this.size, this.mtime});

  final FsEntityKind kind;
  @override
  final int? size;
  @override
  final DateTime? mtime;

  @override
  bool get exists => kind != FsEntityKind.notFound;
  @override
  bool get isDirectory => kind == FsEntityKind.directory;
  @override
  bool get isFile => kind == FsEntityKind.file;
  bool get isSymlink => kind == FsEntityKind.symlink;
}

class FsDirEntry implements AgentDirEntry {
  const FsDirEntry({required this.name, required this.isDirectory});

  @override
  final String name;
  @override
  final bool isDirectory;

  /// Value equality: a directory listing is "unchanged" only when every entry
  /// compares equal (file-tree refresh change detection relies on this).
  @override
  bool operator ==(Object other) =>
      other is FsDirEntry &&
      other.name == name &&
      other.isDirectory == isDirectory;

  @override
  int get hashCode => Object.hash(name, isDirectory);
}

enum FsChangeType { created, modified, deleted, unknown }

class FsChangeEvent {
  const FsChangeEvent({required this.path, required this.type});

  final String path;
  final FsChangeType type;
}

/// A cancellable recursive tree watch started by [FsWatcher.watchTree].
///
/// Callers must [close] the watch when done so the native subscription is
/// cancelled before a replacement watch is started.
class FsTreeWatch {
  const FsTreeWatch({
    required this.events,
    required Future<void> Function() close,
  }) : _close = close;

  final Stream<FsChangeEvent> events;
  final Future<void> Function() _close;

  Future<void> close() => _close();
}

/// Optional [Filesystem] capability: backends that can push change
/// notifications for a directory subtree implement this.
///
/// Backends without a native watch primitive (e.g. SFTP) deliberately do NOT
/// implement it, so callers must feature-detect (`fs is FsWatcher`) and fall
/// back to manual / activity-driven refresh. Treat emitted events as coarse
/// hints — re-read the affected state rather than trusting the payload exactly.
abstract interface class FsWatcher {
  /// Watches anything under [path], recursively.
  ///
  /// The returned [FsTreeWatch] must be [FsTreeWatch.close]d when the watch is
  /// no longer needed.
  FsTreeWatch watchTree(String path);
}

/// Host filesystem surface, which *is* the agent [`AgentFileSystem`] port:
/// agent packages receive an instance of this interface directly, with no
/// adapter and no per-call copying of stat / dir-entry values.
abstract interface class Filesystem implements AgentWritableFileSystem {
  @override
  p.Context get pathContext;

  /// How this plane addresses bytes.
  ///
  /// Derived from [pathContext] by every implementation; nothing outside the
  /// plane is allowed to decide it. The agent-runtime port ([AgentWritableFileSystem]
  /// in contracts) exposes the same fact under the same name, and
  /// `AgentFilesystemAdapter` forwards it, so plans and sandboxes read the
  /// plane's answer instead of inferring one from a path string.
  PathAddressing get addressing;

  /// Whether writes cross a network/exec hop instead of the local disk.
  ///
  /// Remote planes pay one round-trip per operation: launch staging batches a
  /// manifest into a single remote script, and same-host trees are copied with
  /// a server-side `cp` instead of streaming their bytes through this process.
  @override
  bool get isRemote;

  @override
  Future<FsStat> stat(String path);
  @override
  Future<void> ensureDir(String path);
  @override
  Future<void> removeRecursive(String path);
  @override
  Future<void> rename(String from, String to);

  @override
  Future<String?> readString(String path);
  @override
  Future<List<int>?> readBytes(String path);
  @override
  Future<void> writeString(String path, String content);
  @override
  Future<void> writeBytes(String path, List<int> bytes);

  /// Up to [length] bytes from [offset]. Null if missing. Shorter at EOF.
  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length);

  /// Create if missing; append [bytes] at end.
  @override
  Future<void> appendBytes(String path, List<int> bytes);

  @override
  Future<void> atomicWrite(String path, String content);
  @override
  Future<List<FsDirEntry>> listDir(String path);

  @override
  Future<bool> createSymlink({
    required String target,
    required String linkPath,
  });

  /// Resolved target path when [linkPath] is a symlink; otherwise `null`.
  @override
  Future<String?> readSymlinkTarget(String linkPath);

  /// Canonical absolute path of [path] with all symlinks resolved, or `null`
  /// when it cannot be resolved.
  @override
  Future<String?> resolveSymlink(String path);

  @override
  Future<void> copyTree({required String source, required String destination});

  @override
  Future<void> copyFile(String source, String destination);

  @override
  Future<List<FsDirEntry>> listDirRecursive(String path);

  @override
  Future<String> createTempDir({String? prefix, String? parent});

  @override
  Future<void> appendString(String path, String content);
}

/// Link-aware [Filesystem.lstat] for backends without a native no-follow stat.
mixin FilesystemLstatFallback {
  Future<String?> readSymlinkTarget(String linkPath);
  Future<FsStat> stat(String path);

  Future<AgentFileStat> lstat(String path) async {
    if (await readSymlinkTarget(path) != null) {
      return const FsStat(kind: FsEntityKind.symlink);
    }
    return stat(path);
  }
}

/// Staging overlay that records mutations instead of writing them.
///
/// [readDelegate] is the real disk (or home catalog). Callers that need to
/// know whether a path already exists for real — e.g. Windows CLI junction
/// migration — must consult [readDelegate], not overlay [Filesystem.stat].
abstract interface class OverlayFilesystem implements Filesystem {
  Filesystem get readDelegate;

  /// Stages a copy whose destination must stay private (`0600`).
  ///
  /// The overlay records the mode instead of applying it now; backends that
  /// cannot express file modes may fall back to [copyFile].
  Future<void> copyFilePrivate(String source, String destination);
}

/// Disk used for existence checks. Overlay staging must not look like the
/// path already exists on the machine.
Filesystem filesystemDisk(Filesystem fs) =>
    fs is OverlayFilesystem ? fs.readDelegate : fs;

/// Link-aware stat: the returned kind reflects the path itself, not its
/// symlink target.
///
/// [Filesystem.stat] follows symlinks on real backends (dart:io's `FileStat`
/// follows), so a symlink-to-directory reports `kind: directory` and callers
/// cannot tell a link apart from a real directory. [lstat] reports
/// `kind: symlink` instead. Backends may override with a native no-follow stat;
/// this default derives the kind from [Filesystem.readSymlinkTarget] and falls
/// back to [Filesystem.stat].
extension FilesystemLstat on Filesystem {
  Future<FsStat> lstat(String path) async {
    if (await readSymlinkTarget(path) != null) {
      return const FsStat(kind: FsEntityKind.symlink);
    }
    return stat(path);
  }
}
