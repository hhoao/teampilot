import 'dart:convert';

import 'package:path/path.dart' as p;

import '../../../../io/filesystem.dart';
import 'apply_plan.dart';
import 'launch_manifest.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show PathFormatException, RootedPath;

/// [Filesystem] that records mutations into [manifest] and reads through
/// [readDelegate]. Destructive ops are staged only — [readDelegate] is never
/// mutated (safe when it is the control-plane home catalog during off-home prep).
class ManifestFilesystem
    with FilesystemLstatFallback, PathAddressingFromContext
    implements Filesystem, OverlayFilesystem, AgentBytesAtomicWriter {
  ManifestFilesystem({
    required this.manifest,
    required this.readDelegate,
    p.Context? pathContext,
    this.symlinkProjectionRoot,
  }) : pathContext = pathContext ?? readDelegate.pathContext;

  final LaunchManifest manifest;
  @override
  final Filesystem readDelegate;

  /// Staging overlay inherits the transport of the plane it wraps.
  @override
  bool get isRemote => readDelegate.isRemote;

  /// When set, only symlink targets under this root may be represented as
  /// remote symlinks. Links to the local control plane are projected as copy
  /// operations by callers such as [copyTree].
  final String? symlinkProjectionRoot;

  @override
  final p.Context pathContext;

  final Map<String, String> _overlayFiles = {};
  final Map<String, String> _overlaySymlinks = {};
  final Set<String> _overlayDirs = {};
  final List<({String source, String destination})> _overlayCopyOrigins = [];

  String _normalize(String path) => normalizeWorkPath(this, path);

  bool _canProjectSymlinkTarget(String target, String linkPath) {
    final root = symlinkProjectionRoot;
    if (root == null) return true;
    final normalizedRoot = pathContext.normalize(pathContext.absolute(root));
    final effectiveTarget = pathContext.isAbsolute(target)
        ? target
        : pathContext.join(pathContext.dirname(linkPath), target);
    final normalizedTarget = pathContext.normalize(
      pathContext.absolute(effectiveTarget),
    );
    if (normalizedTarget == normalizedRoot ||
        pathContext.isWithin(normalizedRoot, normalizedTarget)) {
      return true;
    }
    // A body the value layer cannot read on this plane cannot be a runtime
    // home; asking the value (not the string) is the only checkable form.
    final rooted = _rootedOnPlane(normalizedTarget);
    return rooted != null && isCliRuntimeHomePath(rooted);
  }

  RootedPath? _rootedOnPlane(String spelled) {
    try {
      return RootedPath.inPlane(spelled, addressing: addressing);
    } on PathFormatException {
      return null;
    }
  }

  String _resolvedSymlinkTarget(String target, String linkPath) {
    if (pathContext.isAbsolute(target)) return _normalize(target);
    return _normalize(pathContext.join(pathContext.dirname(linkPath), target));
  }

  /// When [path] is under an overlay symlink, return the resolved path on
  /// [readDelegate]. When [path] is the symlink itself, return `null` so
  /// callers can treat it as a link node.
  String? _resolveViaOverlaySymlink(String path) {
    path = _normalize(path);
    if (_overlaySymlinks.containsKey(path)) return null;
    var current = path;
    while (true) {
      final parent = pathContext.dirname(current);
      if (parent == current || parent.isEmpty) return null;
      final target = _overlaySymlinks[parent];
      if (target != null) {
        final rel = pathContext.relative(path, from: parent);
        return rel == '.' ? target : pathContext.join(target, rel);
      }
      current = parent;
    }
  }

  String _resolveSourceForManifest(String path) {
    path = _normalize(path);
    for (final copy in _overlayCopyOrigins.reversed) {
      if (path != copy.destination &&
          !pathContext.isWithin(copy.destination, path)) {
        continue;
      }
      final relative = pathContext.relative(path, from: copy.destination);
      final source = relative == '.'
          ? copy.source
          : pathContext.join(copy.source, relative);
      return _resolveViaOverlaySymlink(source) ?? source;
    }
    return _resolveViaOverlaySymlink(path) ?? path;
  }

  void _clearOverlayUnder(String path) {
    path = _normalize(path);
    _overlayFiles.removeWhere(
      (key, _) => key == path || pathContext.isWithin(path, key),
    );
    _overlaySymlinks.removeWhere(
      (key, _) => key == path || pathContext.isWithin(path, key),
    );
    _overlayDirs.removeWhere(
      (key) => key == path || pathContext.isWithin(path, key),
    );
    _overlayCopyOrigins.removeWhere(
      (copy) =>
          copy.destination == path ||
          pathContext.isWithin(path, copy.destination),
    );
  }

  @override
  Future<FsStat> stat(String path) async {
    path = _normalize(path);
    if (_overlayFiles.containsKey(path)) {
      return const FsStat(kind: FsEntityKind.file);
    }
    if (_overlaySymlinks.containsKey(path)) {
      return const FsStat(kind: FsEntityKind.symlink);
    }
    if (_overlayDirs.contains(path)) {
      return const FsStat(kind: FsEntityKind.directory);
    }
    final resolved = _resolveViaOverlaySymlink(path);
    if (resolved != null) {
      // The overlay symlink target may itself be a path staged during this
      // pass (e.g. flavor projection seeded into an installed bundle that the
      // session plugin pool symlinks to). Check the overlay maps for the
      // resolved target before falling through to the read delegate.
      if (_overlayFiles.containsKey(resolved)) {
        return const FsStat(kind: FsEntityKind.file);
      }
      if (_overlaySymlinks.containsKey(resolved)) {
        return const FsStat(kind: FsEntityKind.symlink);
      }
      if (_overlayDirs.contains(resolved)) {
        return const FsStat(kind: FsEntityKind.directory);
      }
      return readDelegate.stat(_resolveSourceForManifest(resolved));
    }
    return readDelegate.stat(_resolveSourceForManifest(path));
  }

  @override
  Future<void> ensureDir(String path) async {
    path = _normalize(path);
    var current = pathContext.rootPrefix(path);
    for (final part in pathContext.split(path)) {
      if (part == current || part.isEmpty) continue;
      current = current.isEmpty ? part : pathContext.join(current, part);
      if (_overlaySymlinks.containsKey(current)) {
        return;
      }
      _overlayDirs.add(current);
      manifest.ensureDir(current);
    }
    if (_overlaySymlinks.containsKey(path)) return;
    _overlayDirs.add(path);
    manifest.ensureDir(path);
  }

  @override
  Future<void> removeRecursive(String path) async {
    _clearOverlayUnder(path);
    manifest.removeRecursive(path);
  }

  @override
  Future<void> rename(String from, String to) async {
    final symlinkTarget = _overlaySymlinks.remove(from);
    if (symlinkTarget != null) {
      _clearOverlayUnder(from);
      await ensureDir(pathContext.dirname(to));
      _overlaySymlinks[to] = symlinkTarget;
      manifest.symlink(linkPath: to, target: symlinkTarget);
      manifest.removeRecursive(from);
      return;
    }
    final content = _overlayFiles.remove(from);
    if (content != null) {
      _clearOverlayUnder(from);
      await ensureDir(pathContext.dirname(to));
      _overlayFiles[to] = content;
      manifest.writeFile(to, content);
      manifest.removeRecursive(from);
      return;
    }

    final stat = await readDelegate.stat(from);
    if (stat.isFile) {
      final bytes = await readDelegate.readBytes(from);
      if (bytes != null) {
        await writeString(to, utf8.decode(bytes, allowMalformed: true));
        manifest.removeRecursive(from);
      }
      return;
    }
    if (stat.isSymlink) {
      final target = await readDelegate.readSymlinkTarget(from);
      if (target != null) {
        await createSymlink(target: target, linkPath: to);
        manifest.removeRecursive(from);
      }
      return;
    }
    if (stat.isDirectory) {
      manifest.rename(from: from, to: to);
      _clearOverlayUnder(from);
    }
  }

  @override
  Future<String?> readString(String path) async {
    path = _normalize(path);
    final overlay = _overlayFiles[path];
    if (overlay != null) return overlay;
    final mapped = _resolveSourceForManifest(path);
    final mappedOverlay = _overlayFiles[mapped];
    if (mappedOverlay != null) return mappedOverlay;
    return readDelegate.readString(mapped);
  }

  @override
  Future<List<int>?> readBytes(String path) async {
    path = _normalize(path);
    final overlay = _overlayFiles[path];
    if (overlay != null) return utf8.encode(overlay);
    final mapped = _resolveSourceForManifest(path);
    final mappedOverlay = _overlayFiles[mapped];
    if (mappedOverlay != null) return utf8.encode(mappedOverlay);
    return readDelegate.readBytes(mapped);
  }

  @override
  Future<void> writeString(String path, String content) async {
    path = _normalize(path);
    final dest = _resolveViaOverlaySymlink(path) ?? path;
    await ensureDir(pathContext.dirname(dest));
    _overlayFiles[dest] = content;
    manifest.writeFile(dest, content);
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    await writeString(path, utf8.decode(bytes, allowMalformed: true));
  }

  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length) async {
    final all = await readBytes(path);
    if (all == null) return null;
    if (offset >= all.length) return <int>[];
    final end = (offset + length).clamp(0, all.length);
    return all.sublist(offset, end);
  }

  @override
  Future<void> appendBytes(String path, List<int> bytes) async {
    final existing = await readBytes(path) ?? <int>[];
    await writeBytes(path, [...existing, ...bytes]);
  }

  @override
  Future<void> atomicWrite(String path, String content) async =>
      writeString(path, content);

  /// One recorded write, not a temp file plus a rename: the manifest is
  /// replayed as a single remote operation, and staging has no temp namespace.
  @override
  Future<void> atomicWriteBytes(String path, List<int> bytes, {int? mode}) =>
      writeBytes(path, bytes);

  @override
  Future<List<FsDirEntry>> listDir(String path) async {
    path = _normalize(path);
    final symlinkTarget = _overlaySymlinks[path];
    if (symlinkTarget != null) {
      return listDir(symlinkTarget);
    }
    final resolved = _resolveViaOverlaySymlink(path);
    if (resolved != null) {
      return readDelegate.listDir(_resolveSourceForManifest(resolved));
    }

    final names = <String>{};
    final entries = <FsDirEntry>[];
    // Base listing from the read delegate when the dir is already real there.
    // ensureDir walks parents into _overlayDirs (e.g. $HOME when staging a
    // session tree under it); a real home must still be listed (Cursor
    // passthrough listDir($HOME)). A copyTree recorded earlier in this pass is
    // redirected to its source, since the real `cp` only happens at flush.
    final realPath = _resolveSourceForManifest(path);
    final realStat = await readDelegate.stat(realPath);
    if (realStat.exists && realStat.isDirectory) {
      for (final entry in await readDelegate.listDir(realPath)) {
        names.add(entry.name);
        entries.add(entry);
      }
    }
    // Surface entries staged during this pass so writers can read back what
    // they wrote (e.g. the plugin writer scans the pool it just materialized).
    final prefix = '$path${pathContext.separator}';
    for (final file in _overlayFiles.keys) {
      final rel = _directChild(prefix, file);
      if (rel != null && names.add(rel)) {
        entries.add(FsDirEntry(name: rel, isDirectory: false));
      }
    }
    for (final dir in _overlayDirs) {
      final rel = _directChild(prefix, dir);
      if (rel != null && names.add(rel)) {
        entries.add(FsDirEntry(name: rel, isDirectory: true));
      }
    }
    for (final link in _overlaySymlinks.keys) {
      final rel = _directChild(prefix, link);
      if (rel != null && names.add(rel)) {
        entries.add(FsDirEntry(name: rel, isDirectory: false));
      }
    }
    entries.sort((a, b) => a.name.compareTo(b.name));
    return entries;
  }

  /// Child name if [path] sits directly under [prefix], else `null`.
  String? _directChild(String prefix, String path) {
    if (!path.startsWith(prefix) || path.length <= prefix.length) return null;
    final rel = path.substring(prefix.length);
    return rel.contains(pathContext.separator) ? null : rel;
  }

  @override
  Future<List<FsDirEntry>> listDirRecursive(String path) async => readDelegate
      .listDirRecursive(_resolveSourceForManifest(_normalize(path)));

  @override
  Future<bool> createSymlink({
    required String target,
    required String linkPath,
  }) async {
    target = _normalize(target);
    linkPath = _normalize(linkPath);
    if (!_canProjectSymlinkTarget(target, linkPath)) return false;
    await ensureDir(pathContext.dirname(linkPath));
    _overlaySymlinks[linkPath] = target;
    manifest.symlink(linkPath: linkPath, target: target);
    return true;
  }

  @override
  Future<String?> readSymlinkTarget(String linkPath) async =>
      _overlaySymlinks[linkPath] ?? readDelegate.readSymlinkTarget(linkPath);

  @override
  Future<String?> resolveSymlink(String path) async =>
      _overlaySymlinks[path] ?? readDelegate.resolveSymlink(path);

  @override
  Future<void> copyTree({
    required String source,
    required String destination,
  }) async {
    source = _normalize(source);
    destination = _normalize(destination);
    final sourceStat = await stat(source);
    if (sourceStat.isSymlink) {
      final target = await readSymlinkTarget(source);
      if (target != null) {
        if (await createSymlink(target: target, linkPath: destination)) {
          return;
        }
        source = _resolvedSymlinkTarget(target, source);
      }
    }
    final manifestSource = _resolveSourceForManifest(source);
    manifest.copyTree(source: manifestSource, destination: destination);
    _overlayCopyOrigins.removeWhere(
      (copy) =>
          copy.destination == destination ||
          pathContext.isWithin(destination, copy.destination),
    );
    _overlayCopyOrigins.add((source: manifestSource, destination: destination));
    await ensureDir(pathContext.dirname(destination));
    await ensureDir(destination);
    // Do NOT eagerly mirror the tree into the overlay. On a remote plane that
    // read every source file over SFTP just to satisfy a possible later read:
    // materializing the 12MB marketplace cache cost ~98s on Android. The
    // ManifestCopyTree applies the real (mode-preserving) `cp` at flush, and
    // reads of the not-yet-flushed destination are redirected to the source
    // via [_resolveSourceForManifest].
  }

  @override
  Future<void> copyFile(String source, String destination) async {
    source = _normalize(source);
    destination = _normalize(destination);
    manifest.copyFile(
      source: _resolveSourceForManifest(source),
      destination: destination,
    );
    await ensureDir(pathContext.dirname(destination));
  }

  @override
  Future<void> copyFilePrivate(String source, String destination) async {
    source = _normalize(source);
    destination = _normalize(destination);
    manifest.copyFilePrivate(
      source: _resolveSourceForManifest(source),
      destination: destination,
    );
    await ensureDir(pathContext.dirname(destination));
  }

  @override
  Future<String> createTempDir({String? prefix, String? parent}) async {
    final dir = pathContext.join(
      parent ?? pathContext.join('', 'tmp'),
      '${prefix ?? 'manifest'}_${DateTime.now().microsecondsSinceEpoch}',
    );
    await ensureDir(dir);
    return dir;
  }

  @override
  Future<void> appendString(String path, String content) async {
    final existing = (await readString(path)) ?? '';
    await writeString(path, existing + content);
  }
}
