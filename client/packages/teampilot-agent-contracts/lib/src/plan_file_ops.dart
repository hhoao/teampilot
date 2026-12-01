import 'dart:math' as math;

import 'package:path/path.dart' as p;

import 'apply_plan.dart';
import 'apply_ports.dart';
import 'path_convention.dart';

/// The `path` package's view of [AgentFileSystem.addressing].
///
/// A `p.Context` is a *derived* value: the addressing is the fact, the context
/// is one of its projections. Declaring both on the port would give a
/// filesystem two ways to disagree with itself, so the port declares the fact
/// and this extension derives the convenience.
///
/// An implementation may still expose its own `pathContext` member (the host
/// `Filesystem` does); an instance member always shadows this extension, which
/// keeps construction sites free to pass an explicit context.
extension AgentFileSystemPaths on AgentFileSystem {
  p.Context get pathContext => switch (addressing) {
    PathAddressing.windows => p.windows,
    PathAddressing.posix => p.posix,
  };
}

/// Operations the plan interpreters need but not every backend must implement.
///
/// Each one is defined in terms of the port's own primitives, so there is a
/// single implementation instead of one adapter per call site (which is how
/// two subtly different atomic-write orders coexisted: one wrote a temp file,
/// the other routed through the host's `atomicWrite`).
extension AgentFileSystemPlanOps on AgentWritableFileSystem {
  /// Absolute form of [path] with symlinks resolved, even when the tail of the
  /// path does not exist yet.
  ///
  /// Resolution happens on the deepest *existing* ancestor, not on the whole
  /// path: a plan may create `link/missing.txt` where `link` points outside the
  /// work root, and preflight has to see that escape before the first write.
  /// Resolving only the full path (which is missing, so unresolvable) is how a
  /// sandbox ends up "validating" a path that the next operation cannot use.
  Future<String> canonicalPath(String path) async {
    final context = pathContext;
    var current = context.normalize(context.absolute(path));
    final missing = <String>[];
    while (!(await stat(current)).exists) {
      final parent = context.dirname(current);
      if (parent == current) {
        throw PlanApplyException(
          'Cannot resolve canonical path: $path',
          code: 'canonical_path',
        );
      }
      missing.add(context.basename(current));
      current = parent;
    }
    var canonical = await resolveSymlink(current) ?? current;
    for (final segment in missing.reversed) {
      canonical = context.join(canonical, segment);
    }
    return canonical;
  }

  /// Atomically replaces [path] with [bytes].
  ///
  /// Delegates to the backend when it advertises [AgentBytesAtomicWriter],
  /// otherwise writes a sibling temp file and renames it over the target.
  /// [mode] is best-effort: permission bits are advisory, so a backend without
  /// them is not allowed to fail the write over them.
  Future<void> atomicWriteBytes(
    String path,
    List<int> bytes, {
    int? mode,
  }) async {
    final backend = this;
    if (backend is AgentBytesAtomicWriter) {
      await (backend as AgentBytesAtomicWriter).atomicWriteBytes(
        path,
        bytes,
        mode: mode,
      );
      return;
    }
    final context = pathContext;
    final parent = context.dirname(path);
    await ensureDir(parent);
    final temporary = context.join(
      parent,
      '.${context.basename(path)}.${_tempToken()}.tmp',
    );
    await writeBytes(temporary, bytes);
    try {
      await rename(temporary, path);
    } finally {
      if ((await stat(temporary)).exists) {
        await removeRecursive(temporary);
      }
    }
  }

  /// Removes [path]; a directory only when [recursive] is set.
  Future<void> removePath(String path, {required bool recursive}) async {
    final stat = await this.stat(path);
    if (!stat.exists) return;
    final isLink = await readSymlinkTarget(path) != null;
    if (!recursive && stat.isDirectory && !isLink) {
      throw PlanApplyException(
        'Refusing to remove a directory without recursive: $path',
        code: 'remove_directory',
      );
    }
    await removeRecursive(path);
  }

  /// Copies [source] to [destination], then drops every path segment listed in
  /// [excludedSegments] (VCS metadata, scratch dirs) from the copy.
  Future<void> copyTreeExcluding({
    required String source,
    required String destination,
    List<String> excludedSegments = const [],
  }) async {
    await copyTree(source: source, destination: destination);
    if (excludedSegments.isEmpty) return;
    final context = pathContext;
    final entries = await listDirRecursive(destination);
    for (final entry in entries) {
      final parts = context.split(entry.name);
      if (!excludedSegments.any(parts.contains)) continue;
      await removeRecursive(context.join(destination, entry.name));
    }
  }

  static final math.Random _random = math.Random();

  static String _tempToken() =>
      _random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0');
}
