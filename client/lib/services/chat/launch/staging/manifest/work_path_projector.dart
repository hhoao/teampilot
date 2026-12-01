import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show
        AbsoluteSymlinkTarget,
        PathAddressing,
        PathFormatException,
        RelativePath,
        RootedPath;

import '../../../../../utils/logging/logger.dart';
import '../../../../io/filesystem.dart';
import '../../../../remote/runtime_materialization_policy.dart';
import 'apply_plan.dart';
import 'blob_store.dart';
import 'launch_manifest.dart';

export 'launch_manifest.dart' show LaunchManifest;

/// A path on the plane that owns the plan's *source* bytes (the control-plane
/// home, or an installed bundle read through [Filesystem]).
///
/// Both planes are usually POSIX — or both Windows — so `RootedPath.addressing`
/// cannot tell a source path from a work path. This newtype can: a value of one
/// plane cannot be handed to a function that takes the other, which is where a
/// swapped `homeRoot`/`workRoot` used to compile and silently rewrite every
/// operation onto the wrong machine.
final class SourcePath {
  const SourcePath(this.value);

  final RootedPath value;

  @override
  String toString() => value.canonical;
}

/// A path on the machine the plan is applied to.
///
/// Produced by [_WorkPathProjector._project] — a manifest string becomes a work
/// path there and nowhere else.
final class WorkPath {
  const WorkPath(this.value);

  final RootedPath value;

  @override
  String toString() => value.canonical;
}

final class ApplyPlanBuild {
  const ApplyPlanBuild({
    required this.plan,
    required this.blobs,
    required this.providedLinks,
  });

  final ApplyPlan plan;
  final MemoryBlobStore blobs;
  final int providedLinks;
}

Future<ApplyPlanBuild> buildApplyPlan({
  required LaunchManifest manifest,
  required Filesystem sourceFs,
  required Filesystem workFs,
  required String homeRoot,
  required String workRoot,
  RuntimeMaterializationPolicy policy = const RuntimeMaterializationPolicy(),
  bool? serverSideCopyOverride,
}) {
  return _WorkPathProjector(
    manifest: manifest,
    sourceFs: sourceFs,
    workFs: workFs,
    // Each root is read on the plane that owns it, never on the other one: the
    // home root belongs to the source filesystem, the work root to the work
    // filesystem, and only each of them knows how its paths are spelled.
    homeRoot: SourcePath(
      RootedPath.inPlane(homeRoot, addressing: sourceFs.addressing),
    ),
    workRoot: WorkPath(
      RootedPath.inPlane(workRoot, addressing: workFs.addressing),
    ),
    policy: policy,
    serverSideCopyOverride: serverSideCopyOverride,
  ).build();
}

/// Stamp written next to a work-machine shared bundle so later launches can
/// keep the session link without re-uploading the tree.
const String sharedBundleStampFileName = '.teampilot-bundle-stamp';

/// Work-plane directory holding content-addressed copies of shared bundles
/// (`<workRoot>/.teampilot-bundles/<stamp>/plugins/…`).
const String bundleGenerationsDirName = '.teampilot-bundles';

/// Work-plane top-level roots whose trees are shared by every session on a
/// machine (`<workRoot>/plugins`, `<workRoot>/skills`). `cli-defaults` and
/// workspace config are already mirrored by `WorkMachineMaterializer`.
const Set<String> _sharedBundleRoots = {'plugins', 'skills'};

/// [spelled] as a value on [addressing]'s plane, or `null` when that plane
/// cannot express it.
///
/// The projector receives arbitrary strings from app code (UI, config, plugin
/// install), so "not a path here" is a normal answer rather than an error —
/// the path may belong to the other plane, and the caller tries that next.
RootedPath? _tryRooted(String spelled, PathAddressing addressing) {
  try {
    return RootedPath.inPlane(spelled, addressing: addressing);
  } on PathFormatException {
    return null;
  }
}

final class _WorkPathProjector {
  _WorkPathProjector({
    required this.manifest,
    required this.sourceFs,
    required this.workFs,
    required this.homeRoot,
    required this.workRoot,
    this.policy = const RuntimeMaterializationPolicy(),
    this.serverSideCopyOverride,
  }) : // When both planes are the same remote filesystem, the bytes are
       // already on the work machine: copying them into the phone (as blobs)
       // and uploading them back is pure overhead.
       serverSideCopy =
           serverSideCopyOverride ??
           (identical(sourceFs, workFs) && workFs.isRemote);

  final LaunchManifest manifest;
  final Filesystem sourceFs;
  final Filesystem workFs;
  final RuntimeMaterializationPolicy policy;
  final bool? serverSideCopyOverride;
  final bool serverSideCopy;
  final SourcePath homeRoot;
  final WorkPath workRoot;
  final MemoryBlobStore blobs = MemoryBlobStore();
  final List<ApplyOp> _ops = [];
  int _providedLinks = 0;

  /// `<workRoot>/.teampilot-bundles` as one name, so a generation is built by
  /// appending names instead of joining strings.
  late final RelativePath _bundleGenerationsDir = RelativePath.parse(
    bundleGenerationsDirName,
    addressing: workFs.addressing,
  );
  late final RelativePath _bundleStampFile = RelativePath.parse(
    sharedBundleStampFileName,
    addressing: workFs.addressing,
  );

  /// Shared bundles already emitted (or validated) in this plan, so a tree is
  /// never shipped twice in the same overlay.
  final Set<RootedPath> _seededBundles = <RootedPath>{};
  final Map<RootedPath, String?> _remoteBundleStamps = <RootedPath, String?>{};

  Future<ApplyPlanBuild> build() async {
    for (
      var entryIndex = 0;
      entryIndex < manifest.entries.length;
      entryIndex++
    ) {
      final entry = manifest.entries[entryIndex];
      switch (entry) {
        case ManifestEnsureDir(:final path):
          // Host dirs outside the work plane (/var, USERPROFILE, HOME) are
          // already on the machine. 8.3 vs long paths on Windows make the
          // ancestor check miss; skipping is the work-plane no-op.
          final projected = _project(path);
          if (projected != null) {
            _assertPath(projected);
            _ops.add(ApplyEnsureDir(projected.value));
          }
        case ManifestWriteFile(:final path, :final content):
          await _addWriteFile(path, content);
        case ManifestRemoveRecursive(:final path):
          _ops.add(ApplyRemove(_projectRequired(path).value));
        case ManifestRename(:final from, :final to):
          _ops.add(
            ApplyRename(
              from: _projectRequired(from).value,
              to: _projectRequired(to).value,
            ),
          );
        case ManifestSymlink(:final linkPath, :final target):
          await _addSymlink(
            linkPath: linkPath,
            target: target,
            entryIndex: entryIndex,
          );
        case ManifestCopyFile(
          :final source,
          :final destination,
          :final private,
        ):
          await _addCopyFile(
            source: source,
            destination: _projectRequired(destination),
            entryIndex: entryIndex,
            private: private,
          );
        case ManifestCopyTree(:final source, :final destination):
          await _addCopyTree(
            source: source,
            destination: _projectRequired(destination),
            entryIndex: entryIndex,
          );
      }
    }
    return ApplyPlanBuild(
      plan: ApplyPlan(workRoot: workRoot.value, ops: _ops),
      blobs: blobs,
      providedLinks: _providedLinks,
    );
  }

  Future<void> _addWriteFile(String path, String content) async {
    final projected = _projectRequired(path);
    final bytes = utf8.encode(content);
    if (bytes.length <= applyPlanInlineLimitBytes) {
      _ops.add(ApplyWriteInline(path: projected.value, content: content));
      return;
    }
    _ops.add(
      ApplyWriteBlob(path: projected.value, sha256: await _storeBlob(bytes)),
    );
  }

  Future<void> _addSymlink({
    required String linkPath,
    required String target,
    required int entryIndex,
  }) async {
    final projectedLink = _projectRequired(linkPath);
    final resolvedTarget = _resolveTarget(target: target, linkPath: linkPath);
    final projectedTarget = _project(resolvedTarget);
    if (projectedTarget == null) {
      await _materializeUnprojectable(
        source: resolvedTarget,
        destination: projectedLink,
        entryIndex: entryIndex,
      );
      return;
    }
    // Keep the link when the target is created in this plan (a first-fill
    // hole): seeding it from sourceFs would fight the later writes.
    if (_planCreates(resolvedTarget)) {
      _ops.add(_absoluteLink(projectedLink, projectedTarget));
      return;
    }
    // Shared bundles (plugins/skills) live once per work machine.
    // Seed a content generation instead of copying the tree into every
    // session's link path; later launches reuse it and only re-link.
    final seededTarget = await _seedSharedBundle(
      source: resolvedTarget,
      candidate: projectedTarget,
      linkPath: projectedLink,
    );
    if (seededTarget != null) {
      _ops.add(_absoluteLink(projectedLink, seededTarget));
      return;
    }
    if (await _isProvided(resolvedTarget, projectedTarget)) {
      _providedLinks++;
      _ops.add(_absoluteLink(projectedLink, projectedTarget));
      return;
    }
    // Copy only when sourceFs already has content that remote does not.
    if (!await _sourceHasContent(resolvedTarget)) {
      _ops.add(_absoluteLink(projectedLink, projectedTarget));
      return;
    }
    await _materializeUnprojectable(
      source: resolvedTarget,
      destination: projectedLink,
      entryIndex: entryIndex,
    );
  }

  /// A link whose body is another work-plane path — every link this projector
  /// emits. The body is absolute on the work machine, not relative to the
  /// link's directory, hence [AbsoluteSymlinkTarget].
  ApplySymlink _absoluteLink(WorkPath linkPath, WorkPath target) =>
      ApplySymlink(
        linkPath: linkPath.value,
        target: AbsoluteSymlinkTarget(target.value),
      );

  /// Whether [candidate] sits under a machine-shared bundle root.
  bool _isSharedBundleRoot(WorkPath candidate) {
    final rel = candidate.value.relativeTo(workRoot.value);
    if (rel == null) return false;
    return _sharedBundleRoots.contains(rel.segments.first);
  }

  /// Seeds (or reuses) a machine-shared directory bundle on the work plane.
  ///
  /// Returns the path the session link must point at, or null when this is not
  /// a shared bundle (non-bundle path, file target, same-machine flush, or a
  /// nested/self link): those carry per-session mutable state and must keep the
  /// caller's copy path.
  ///
  /// Seeded trees are content-addressed (`<workRoot>/.teampilot-bundles/<stamp>`)
  /// so an update never deletes a tree another session is running from, and a
  /// re-seed never needs a destructive `rm -rf` (which would race concurrent
  /// team launches). Old generations are left in place; they are a few MB and
  /// are shared by every later launch that resolves to the same stamp.
  Future<WorkPath?> _seedSharedBundle({
    required String source,
    required WorkPath candidate,
    required WorkPath linkPath,
  }) async {
    // Same filesystem: the target already is the source, nothing to ship.
    if (identical(sourceFs, workFs)) return null;
    if (candidate.value == linkPath.value) return null;
    if (candidate.value.contains(linkPath.value) ||
        linkPath.value.contains(candidate.value)) {
      return null;
    }
    if (!_isSharedBundleRoot(candidate)) return null;
    if (!(await sourceFs.stat(source)).isDirectory) return null;

    final relPaths = await _bundleFileRelPaths(source);
    final stamp = await _bundleStamp(source, relPaths);
    final generation = _bundleGenerationDir(candidate, stamp);
    _providedLinks++;
    // The marker member is written last, so a matching stamp also proves the
    // previous extraction finished.
    final remoteStamp = await _remoteBundleStamp(generation);
    if (remoteStamp == stamp) return generation;
    if (!_seededBundles.add(generation.value)) return generation;

    appLogger.d(
      '[session-launch] bundle-seed dest=$generation source=$candidate '
      'files=${relPaths.length}',
    );
    final entries = <ApplyTreeEntry>[];
    for (final rel in relPaths) {
      final bytes = await sourceFs.readBytes(
        sourceFs.pathContext.join(source, rel),
      );
      if (bytes == null) continue;
      entries.add(
        ApplyTreeEntry(
          // Produced by the source listing, so it is parsed on that plane; the
          // value itself is plane-neutral (`/`-joined) and is consumed below
          // the work-plane destination.
          rel: RelativePath.parse(rel, addressing: sourceFs.addressing),
          sha256: await _storeBlob(bytes),
        ),
      );
    }
    if (entries.isEmpty) {
      _ops.add(ApplyEnsureDir(generation.value));
    } else {
      _ops.add(ApplyTree(dest: generation.value, entries: entries));
    }
    _ops.add(
      ApplyWriteBlob(
        path: generation.value.child(_bundleStampFile),
        sha256: await _storeBlob(utf8.encode(stamp)),
        mode: 0x1a4,
      ),
    );
    return generation;
  }

  /// Content-addressed location for a shared bundle generation.
  WorkPath _bundleGenerationDir(WorkPath candidate, String stamp) {
    // `candidate` is strictly inside workRoot — `_isSharedBundleRoot` rejected
    // the root itself and everything outside it.
    final rel = candidate.value.relativeTo(workRoot.value)!;
    return WorkPath(
      workRoot.value
          .child(_bundleGenerationsDir)
          .child(
            RelativePath.parse(
              stamp.substring(0, 16),
              addressing: workFs.addressing,
            ),
          )
          .child(rel),
    );
  }

  Future<String?> _remoteBundleStamp(WorkPath generation) async {
    if (_remoteBundleStamps.containsKey(generation.value)) {
      return _remoteBundleStamps[generation.value];
    }
    final stamp = await workFs.readString(
      generation.value.child(_bundleStampFile).canonical,
    );
    _remoteBundleStamps[generation.value] = stamp;
    return stamp;
  }

  /// Files to ship for a shared bundle: directories dropped, VCS/scratch
  /// metadata dropped, and any stale marker from the source ignored.
  Future<List<String>> _bundleFileRelPaths(String source) async {
    final entries = await sourceFs.listDirRecursive(source);
    final rels = <String>[];
    for (final entry in entries) {
      if (entry.isDirectory) continue;
      final rel = entry.name;
      if (!policy.includesPath(rel)) continue;
      if (sourceFs.pathContext.basename(rel) == sharedBundleStampFileName) {
        continue;
      }
      rels.add(rel);
    }
    rels.sort();
    return rels;
  }

  Future<String> _bundleStamp(String source, List<String> relPaths) async {
    final buffer = StringBuffer();
    for (final rel in relPaths) {
      final stat = await sourceFs.stat(sourceFs.pathContext.join(source, rel));
      buffer
        ..write(rel)
        ..write('\t')
        ..write(stat.size ?? 0)
        ..write('\t')
        ..write(stat.mtime?.millisecondsSinceEpoch ?? 0)
        ..write('\n');
    }
    return contentSha256Hex(utf8.encode(buffer.toString()));
  }

  Future<bool> _sourceHasContent(String path) async {
    final stat = await sourceFs.lstat(path);
    return stat.isFile || stat.isDirectory || stat.isSymlink;
  }

  Future<void> _materializeUnprojectable({
    required String source,
    required WorkPath destination,
    required int entryIndex,
    Set<String>? visited,
  }) async {
    final seen = visited ?? <String>{};
    if (!seen.add(source)) {
      throw StateError('symlink target cycle: $source');
    }
    final stat = await sourceFs.lstat(source);
    if (stat.isFile) {
      appLogger.d(
        '[session-launch] apply-plan materialize file not on work plane '
        'dest=$destination source=$source',
      );
      await _addCopyFile(
        source: source,
        destination: destination,
        entryIndex: entryIndex,
      );
      return;
    }
    if (stat.isDirectory) {
      appLogger.d(
        '[session-launch] apply-plan materialize dir not on work plane '
        'dest=$destination source=$source',
      );
      await _addCopyTree(
        source: source,
        destination: destination,
        entryIndex: entryIndex,
      );
      return;
    }
    if (stat.isSymlink) {
      final nextTarget = await sourceFs.readSymlinkTarget(source);
      if (nextTarget != null) {
        await _materializeUnprojectable(
          source: _resolveTarget(target: nextTarget, linkPath: source),
          destination: destination,
          entryIndex: entryIndex,
          visited: seen,
        );
        return;
      }
    }
    throw StateError('symlink target cannot be projected: $source');
  }

  String _resolveTarget({required String target, required String linkPath}) {
    final context = sourceFs.pathContext;
    final effective = context.isAbsolute(target)
        ? target
        : context.join(context.dirname(linkPath), target);
    return context.normalize(effective);
  }

  Future<void> _addCopyFile({
    required String source,
    required WorkPath destination,
    required int entryIndex,
    bool private = false,
  }) async {
    if (serverSideCopy && !_planCreates(source)) {
      _ops.add(
        ApplyCopyFile(
          source: _sourceValue(source),
          destination: destination.value,
          mode: private ? applyPlanPrivateFileMode : null,
        ),
      );
      return;
    }
    final candidate = _project(source);
    if (candidate != null &&
        !_hasLaterMutationInside(destination, entryIndex) &&
        await _isProvidedFile(source, candidate)) {
      _assertPath(candidate);
      _ops.add(_absoluteLink(destination, candidate));
      _providedLinks++;
      return;
    }
    final bytes = await sourceFs.readBytes(source);
    if (bytes == null) {
      throw StateError('copy file source missing: $source');
    }
    _ops.add(
      ApplyWriteBlob(
        path: destination.value,
        sha256: await _storeBlob(bytes),
        mode: private ? applyPlanPrivateFileMode : null,
      ),
    );
  }

  Future<void> _addCopyTree({
    required String source,
    required WorkPath destination,
    required int entryIndex,
  }) async {
    final copiesIntoItself = _sameOnWorkPlane(source, destination);
    if (serverSideCopy && !_planCreates(source) && !copiesIntoItself) {
      final sourceStat = await sourceFs.stat(source);
      if (!sourceStat.exists) {
        _ops.add(ApplyEnsureDir(destination.value));
        return;
      }
      _ops.add(
        ApplyCopyTree(
          source: _sourceValue(source),
          destination: destination.value,
        ),
      );
      return;
    }
    final candidate = _project(source);
    if (candidate != null &&
        !_hasLaterMutationInside(destination, entryIndex)) {
      if (await _isProvidedDirectory(candidate)) {
        _assertPath(candidate);
        _ops.add(_absoluteLink(destination, candidate));
        _providedLinks++;
        return;
      }
      // A copyTree of a machine-shared bundle behaves like a symlinked bundle:
      // seed the shared generation and link, so the tree is shipped once per
      // work machine instead of once per session.
      final seeded = await _seedSharedBundle(
        source: source,
        candidate: candidate,
        linkPath: destination,
      );
      if (seeded != null) {
        _ops.add(_absoluteLink(destination, seeded));
        return;
      }
    }

    final sourceStat = await sourceFs.stat(source);
    if (!sourceStat.isDirectory) {
      // Staging overlays (Windows CLI junctions) record copyTree of a home
      // that exists only in the overlay. Treat a missing disk source as an
      // empty tree — later writeFile ops in the same plan still apply.
      if (!sourceStat.exists) {
        _ops.add(ApplyEnsureDir(destination.value));
        return;
      }
      throw StateError('copy tree source missing: $source');
    }
    final treeEntries = <ApplyTreeEntry>[];
    var skipped = 0;
    for (final entry in await sourceFs.listDirRecursive(source)) {
      if (entry.isDirectory) continue;
      if (!policy.includesPath(entry.name)) {
        skipped++;
        continue;
      }
      final bytes = await sourceFs.readBytes(
        sourceFs.pathContext.join(source, entry.name),
      );
      if (bytes == null) {
        throw StateError('copy tree file missing: ${entry.name}');
      }
      treeEntries.add(
        ApplyTreeEntry(
          // A name sequence from the source listing: parse it on that plane so
          // `\` is read as a separator where it is one, and store the neutral
          // `/`-joined form the work plane consumes.
          rel: RelativePath.parse(entry.name, addressing: sourceFs.addressing),
          sha256: await _storeBlob(bytes),
        ),
      );
    }
    if (skipped > 0) {
      appLogger.d(
        '[session-launch] apply-plan skip metadata '
        'dest=$destination files=$skipped',
      );
    }
    if (treeEntries.isEmpty) {
      _ops.add(ApplyEnsureDir(destination.value));
    } else {
      _ops.add(ApplyTree(dest: destination.value, entries: treeEntries));
    }
  }

  /// A server-side copy source as a value: it is spelled where the bytes were
  /// produced (the source plane), and read by the work machine in the
  /// same-filesystem case this op is emitted for.
  RootedPath _sourceValue(String spelled) =>
      RootedPath.inPlane(spelled, addressing: sourceFs.addressing);

  /// Whether [destination] is [source] itself or below it *on the work plane*.
  ///
  /// The two spellings come from different planes, so the source only answers
  /// this when it is itself a work-plane path — which is exactly the
  /// same-machine copy this guard exists to prevent from recursing.
  bool _sameOnWorkPlane(String source, WorkPath destination) {
    final sourceOnWork = _tryRooted(source, workFs.addressing);
    return sourceOnWork != null && sourceOnWork.contains(destination.value);
  }

  Future<bool> _isProvided(String source, WorkPath candidate) async {
    final sourceStat = await sourceFs.lstat(source);
    if (sourceStat.isFile) {
      return _isProvidedFile(source, candidate);
    }
    if (sourceStat.isDirectory) {
      return _isProvidedDirectory(candidate);
    }
    if (!sourceStat.isSymlink) return false;
    final sourceTarget = await sourceFs.readSymlinkTarget(source);
    final projectedTarget = sourceTarget == null
        ? null
        : _project(sourceTarget);
    if (projectedTarget == null) return false;
    final candidateStat = await workFs.lstat(candidate.value.canonical);
    return candidateStat.isSymlink &&
        await workFs.readSymlinkTarget(candidate.value.canonical) ==
            projectedTarget.value.canonical;
  }

  Future<bool> _isProvidedFile(String source, WorkPath candidate) async {
    if (!(await workFs.lstat(candidate.value.canonical)).isFile) return false;
    final sourceBytes = await sourceFs.readBytes(source);
    final workBytes = await workFs.readBytes(candidate.value.canonical);
    return sourceBytes != null &&
        workBytes != null &&
        contentSha256Hex(sourceBytes) == contentSha256Hex(workBytes);
  }

  Future<bool> _isProvidedDirectory(WorkPath candidate) async {
    final candidateStat = await workFs.lstat(candidate.value.canonical);
    if (candidateStat.isDirectory) return true;
    return candidateStat.isSymlink &&
        (await workFs.stat(candidate.value.canonical)).isDirectory;
  }

  bool _planCreates(String path) {
    // Both sides are still strings: the question spans the two planes ("is this
    // source path created by this plan?"), and `_createdContentPaths` yields
    // source-plane spellings. The projected side is the same spelling the old
    // string model compared, so the answer does not change.
    final context = sourceFs.pathContext;
    final normalized = context.normalize(path);
    for (final entry in manifest.entries) {
      for (final created in _createdContentPaths(entry)) {
        final projected = _project(created);
        if (projected == null) continue;
        final n = context.normalize(projected.value.canonical);
        if (n == normalized || context.isWithin(normalized, n)) {
          return true;
        }
        // copyTree/symlink of a parent covers children (plugin root → skills/).
        // EnsureDir of an ancestor does not — mkdir /tp must not keep every ln.
        if (_coversDescendants(entry) && context.isWithin(n, normalized)) {
          return true;
        }
      }
    }
    return false;
  }

  bool _coversDescendants(LaunchManifestEntry entry) {
    return switch (entry) {
      ManifestCopyTree() ||
      ManifestCopyFile() ||
      ManifestSymlink() ||
      ManifestRename() => true,
      ManifestEnsureDir() ||
      ManifestWriteFile() ||
      ManifestRemoveRecursive() => false,
    };
  }

  Iterable<String> _createdContentPaths(LaunchManifestEntry entry) sync* {
    switch (entry) {
      case ManifestEnsureDir(:final path):
        yield path;
      case ManifestWriteFile(:final path):
        yield path;
      case ManifestCopyFile(:final destination) ||
          ManifestCopyTree(:final destination):
        yield destination;
      case ManifestRename(:final to):
        yield to;
      case ManifestSymlink(:final linkPath):
        yield linkPath;
      case ManifestRemoveRecursive():
        break;
    }
  }

  bool _hasLaterMutationInside(WorkPath destination, int entryIndex) {
    for (var i = entryIndex + 1; i < manifest.entries.length; i++) {
      for (final path in _mutationPaths(manifest.entries[i])) {
        final projected = _project(path);
        if (projected == null) continue;
        if (destination.value.contains(projected.value)) return true;
      }
    }
    return false;
  }

  Iterable<String> _mutationPaths(LaunchManifestEntry entry) sync* {
    switch (entry) {
      case ManifestWriteFile(:final path):
        yield path;
      case ManifestRemoveRecursive(:final path):
        yield path;
      case ManifestRename(:final from, :final to):
        yield from;
        yield to;
      case ManifestSymlink(:final linkPath):
        yield linkPath;
      case ManifestCopyFile(:final destination) ||
          ManifestCopyTree(:final destination):
        yield destination;
      case ManifestEnsureDir():
        break;
    }
  }

  Future<String> _storeBlob(List<int> bytes) async {
    final sha256 = contentSha256Hex(bytes);
    await blobs.put(sha256, bytes);
    return sha256;
  }

  WorkPath _projectRequired(String path) {
    final projected = _project(path);
    if (projected == null) {
      throw StateError('path cannot be projected: $path');
    }
    _assertPath(projected);
    return projected;
  }

  WorkPath? _project(String path) {
    final asWork = _asWorkPath(path);
    if (asWork != null) {
      return asWork;
    }
    final asHome = _tryRooted(path, sourceFs.addressing);
    if (asHome == null) return null;
    if (homeRoot.value.contains(asHome)) {
      if (asHome == homeRoot.value) return WorkPath(workRoot.value);
      // `contains` plus "not the root itself" is exactly a strict descendant,
      // so the relative path exists.
      return _joinOntoWork(asHome.relativeTo(homeRoot.value)!);
    }
    // Cursor/Codex Windows junctions relocate HOME to LOCALAPPDATA so the
    // CLI stays under MAX_PATH. Staging writes that physical home; keep it.
    if (isCliRuntimeHomePath(asHome)) {
      // The physical home is a directory on the work machine that is spelled
      // on the source plane. This only happens between two planes that address
      // the same way, so its canonical spelling is that same value read on the
      // work plane.
      return WorkPath(
        RootedPath.inPlane(asHome.canonical, addressing: workFs.addressing),
      );
    }
    return null;
  }

  WorkPath? _asWorkPath(String path) {
    bool underWork(RootedPath candidate) => workRoot.value.contains(candidate);

    final asWork = _tryRooted(path, workFs.addressing);
    if (asWork != null && underWork(asWork)) return WorkPath(asWork);
    // Windows staging can join POSIX work roots with `\`. The work plane is
    // still POSIX, so rewrite separators before membership.
    if (workFs.pathContext.style == p.Style.posix && path.contains(r'\')) {
      final asPosix = _tryRooted(path.replaceAll(r'\', '/'), workFs.addressing);
      if (asPosix != null && underWork(asPosix)) return WorkPath(asPosix);
    }
    return null;
  }

  WorkPath _joinOntoWork(RelativePath relative) =>
      WorkPath(workRoot.value.child(relative));

  void _assertPath(WorkPath path) {
    assertApplyPath(path: path.value, workRoot: workRoot.value);
  }
}
