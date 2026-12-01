import 'dart:io';

import 'package:teampilot/services/io/filesystem.dart';
import 'package:teampilot/services/chat/launch/staging/manifest/apply_plan.dart';
import 'package:teampilot/services/chat/launch/staging/manifest/blob_store.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show AbsoluteSymlinkTarget, RootedPath;

final class WorkPlaneApplier {
  WorkPlaneApplier({
    required Filesystem fs,
    required BlobStore blobs,
    required RootedPath workRoot,
  }) : _fs = fs,
       _blobs = blobs,
       _workRoot = workRoot;

  final Filesystem _fs;
  final BlobStore _blobs;
  final RootedPath _workRoot;

  Future<void> apply(ApplyPlan plan) async {
    if (plan.protocolVersion != applyPlanProtocolVersion) {
      throw StateError('unsupported protocolVersion');
    }
    if (plan.workRoot != _workRoot) {
      throw StateError('workRoot mismatch');
    }

    for (final op in plan.ops) {
      _validateOp(op);
    }
    for (final op in plan.ops) {
      await _applyOp(op);
    }
  }

  void _assertPath(RootedPath path) {
    assertApplyPath(path: path, workRoot: _workRoot);
  }

  void _validateOp(ApplyOp op) {
    switch (op) {
      case ApplyEnsureDir(:final path) ||
          ApplyRemove(:final path) ||
          ApplyWriteInline(:final path) ||
          ApplyWriteBlob(:final path):
        _assertPath(path);
      case ApplyRename(:final from, :final to):
        _assertPath(from);
        _assertPath(to);
      case ApplyTree(:final dest, :final entries):
        _assertPath(dest);
        for (final entry in entries) {
          _assertPath(dest.child(entry.rel));
        }
      case ApplySymlink(:final linkPath, :final target):
        _assertPath(linkPath);
        // Only an absolute body can leave the tree; a relative one is resolved
        // against the link's own directory and cannot climb out of it.
        if (target is AbsoluteSymlinkTarget) {
          _assertPath(target.value);
        }
      case ApplyCopyFile(:final destination) ||
          ApplyCopyTree(:final destination):
        _assertPath(destination);
    }
  }

  Future<void> _applyOp(ApplyOp op) async {
    switch (op) {
      case ApplyEnsureDir(:final path):
        await _fs.ensureDir(path.canonical);
      case ApplyRemove(:final path):
        await _fs.removeRecursive(path.canonical);
      case ApplyRename(:final from, :final to):
        await _fs.rename(from.canonical, to.canonical);
      case ApplyWriteInline(:final path, :final content):
        await _fs.ensureDir(_parentOf(path));
        await _fs.atomicWrite(path.canonical, content);
      case ApplyWriteBlob(:final path, :final sha256, :final mode):
        final bytes = await _blobs.open(sha256);
        await _fs.ensureDir(_parentOf(path));
        await _fs.writeBytes(path.canonical, bytes);
        _applyMode(path.canonical, mode);
      case ApplyTree(:final dest, :final entries):
        await _fs.ensureDir(dest.canonical);
        for (final entry in entries) {
          final filePath = dest.child(entry.rel);
          final bytes = await _blobs.open(entry.sha256);
          await _fs.ensureDir(_parentOf(filePath));
          await _fs.writeBytes(filePath.canonical, bytes);
          _applyMode(filePath.canonical, entry.mode);
        }
      case ApplySymlink(:final linkPath, :final target):
        await _fs.removeRecursive(linkPath.canonical);
        await _fs.createSymlink(
          target: target.canonical,
          linkPath: linkPath.canonical,
        );
      // Server-side copy ops are emitted only for a remote work plane (SFTP),
      // where the SSH compiler turns them into `cp`/`find` on the host. This
      // in-process applier is kept for plan completeness / tests.
      case ApplyCopyFile(:final source, :final destination):
        await _fs.ensureDir(_parentOf(destination));
        await _fs.copyFile(source.canonical, destination.canonical);
      case ApplyCopyTree(:final source, :final destination):
        await _fs.copyTree(
          source: source.canonical,
          destination: destination.canonical,
        );
    }
  }

  /// The containing directory, spelled on the work plane.
  ///
  /// A root has no parent; ensuring it is the same no-op as ensuring itself.
  static String _parentOf(RootedPath path) => (path.parent ?? path).canonical;

  /// Best-effort permission application after the bytes are written.
  ///
  /// Windows has no POSIX mode bits; the local checkout skips it like the
  /// provider auth store does.
  void _applyMode(String path, int? mode) {
    if (mode == null || Platform.isWindows) return;
    try {
      Process.runSync('chmod', [mode.toRadixString(8), path]);
    } on Object {
      // Best effort: content is already in place.
    }
  }
}
