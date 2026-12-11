import '../io/filesystem.dart';

/// Byte/entry totals for one directory tree.
class TreeMeasure {
  const TreeMeasure({
    required this.bytes,
    required this.files,
    required this.dirs,
  });

  static const TreeMeasure empty = TreeMeasure(bytes: 0, files: 0, dirs: 0);

  final int bytes;
  final int files;
  final int dirs;
}

/// Measures directory trees over the [Filesystem] port.
///
/// Symlinks are never followed and contribute no bytes: a session runtime tree
/// links skills, plugins and caches into stores shared by every session, so
/// walking a link would double-count and could later delete shared bytes.
class DirectorySizer {
  const DirectorySizer();

  /// Emit at most once per interval, with an entry-count floor so a fast tree
  /// still reports before the walk ends.
  static const Duration _reportInterval = Duration(milliseconds: 100);
  static const int _reportEvery = 200;

  Future<TreeMeasure> measure(
    Filesystem fs,
    String root, {
    bool Function()? isCancelled,
    void Function(TreeMeasure progress)? onProgress,
    void Function(String relativePath, int bytes)? onFile,
  }) async {
    final rootStat = await fs.lstat(root);
    if (rootStat.kind == FsEntityKind.file) {
      final size = rootStat.size ?? 0;
      onFile?.call(fs.pathContext.basename(root), size);
      return TreeMeasure(bytes: size, files: 1, dirs: 0);
    }
    if (rootStat.kind != FsEntityKind.directory) return TreeMeasure.empty;

    var bytes = 0;
    var files = 0;
    var dirs = 0;
    var seen = 0;
    final reportClock = Stopwatch()..start();
    final pending = <String>[root];
    while (pending.isNotEmpty) {
      if (isCancelled?.call() ?? false) break;
      final dir = pending.removeLast();
      final List<FsDirEntry> entries;
      try {
        entries = await fs.listDir(dir);
      } on Object {
        continue;
      }
      for (final entry in entries) {
        final path = fs.pathContext.join(dir, entry.name);
        final stat = await fs.lstat(path);
        switch (stat.kind) {
          case FsEntityKind.directory:
            dirs++;
            pending.add(path);
          case FsEntityKind.file:
            final size = stat.size ?? 0;
            bytes += size;
            files++;
            onFile?.call(fs.pathContext.relative(path, from: root), size);
          case FsEntityKind.symlink:
          case FsEntityKind.notFound:
            break;
        }
        seen++;
        final due = reportClock.elapsed >= _reportInterval;
        if (due || seen % _reportEvery == 0) {
          reportClock.reset();
          onProgress?.call(TreeMeasure(bytes: bytes, files: files, dirs: dirs));
          // Yield so a large local tree does not starve the frame loop.
          await Future<void>.delayed(Duration.zero);
        }
      }
    }
    final total = TreeMeasure(bytes: bytes, files: files, dirs: dirs);
    onProgress?.call(total);
    return total;
  }
}
