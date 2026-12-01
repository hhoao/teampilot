import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    as contracts;

import 'apply_plan.dart';
import 'blob_store.dart';
import '../../../../remote/runtime_materialization_policy.dart';

Future<contracts.ApplyPlan> buildRemoteApplyPlan({
  required ApplyPlan plan,
  required BlobStore blobs,
}) async {
  final operations = <contracts.ConfigOperation>[];
  // Every WriteBytes operation references a blob, so the plan must carry the
  // bytes. Inline writes have them in-hand; blob/tree writes are read from the
  // store. Opening inline digests from the store (as a previous version did)
  // fails because inline content is never stored.
  final blobsByDigest = <String, contracts.PlanBlob>{};
  // The staging model spells every path in the remote POSIX plane, so both the
  // root and its operations are rooted values on that plane.
  final workRoot = contracts.RootedPath.inPlane(
    plan.workRoot,
    addressing: contracts.PathAddressing.posix,
  );

  Future<void> retain(String digest) async {
    if (blobsByDigest.containsKey(digest)) return;
    blobsByDigest[digest] = contracts.PlanBlob.fromBytes(
      await blobs.open(digest),
    );
  }

  for (var index = 0; index < plan.ops.length; index++) {
    final op = plan.ops[index];
    final id = 'op-$index';
    switch (op) {
      case ApplyEnsureDir(:final path):
        // The root itself is created by the apply step; only its children are
        // operations. A path outside the root is not skipped — `_relative`
        // rejects it below.
        final rooted = contracts.RootedPath.inPlane(
          path,
          addressing: contracts.PathAddressing.posix,
        );
        if (rooted != workRoot) {
          operations.add(
            contracts.EnsureDirectory(id: id, path: _relative(workRoot, path)),
          );
        }
      case ApplyRemove(:final path):
        operations.add(
          contracts.RemovePath(id: id, path: _relative(workRoot, path)),
        );
      case ApplyRename(:final from, :final to):
        operations.add(
          contracts.RenamePath(
            id: id,
            from: _relative(workRoot, from),
            to: _relative(workRoot, to),
          ),
        );
      case ApplySymlink(:final linkPath, :final target):
        operations.add(
          contracts.SymlinkPath(
            id: id,
            path: _relative(workRoot, linkPath),
            target: target,
          ),
        );
      case ApplyWriteInline(:final path, :final content):
        final blob = contracts.PlanBlob.fromBytes(utf8.encode(content));
        blobsByDigest[blob.digest] = blob;
        operations.add(
          contracts.WriteBytes(
            id: id,
            path: _relative(workRoot, path),
            blobDigest: blob.digest,
          ),
        );
      case ApplyWriteBlob(:final path, :final sha256):
        await retain(sha256);
        operations.add(
          contracts.WriteBytes(
            id: id,
            path: _relative(workRoot, path),
            blobDigest: sha256,
            mode: op.mode,
          ),
        );
      case ApplyCopyFile(:final source, :final destination, :final mode):
        operations.add(
          contracts.CopyFile(
            id: id,
            source: contracts.RootedPath.inPlane(
              source,
              addressing: contracts.PathAddressing.posix,
            ),
            path: _relative(workRoot, destination),
            mode: mode,
          ),
        );
      case ApplyCopyTree(:final source, :final destination):
        operations.add(
          contracts.CopyDirectory(
            id: id,
            source: contracts.RootedPath.inPlane(
              source,
              addressing: contracts.PathAddressing.posix,
            ),
            path: _relative(workRoot, destination),
            excludedSegments: RuntimeMaterializationPolicy.excludedSegments,
          ),
        );
      case ApplyTree(:final dest, :final entries):
        for (var entryIndex = 0; entryIndex < entries.length; entryIndex++) {
          final entry = entries[entryIndex];
          await retain(entry.sha256);
          operations.add(
            contracts.WriteBytes(
              id: '$id-$entryIndex',
              path: _relative(workRoot, p.posix.join(dest, entry.rel)),
              blobDigest: entry.sha256,
              mode: entry.mode,
            ),
          );
        }
    }
  }
  return contracts.ApplyPlan(
    workRoot: workRoot,
    operations: operations,
    blobs: blobsByDigest.values.toList(growable: false),
  );
}

contracts.RelativePath _relative(contracts.RootedPath workRoot, String path) {
  final relative = contracts.RootedPath.inPlane(
    path,
    addressing: contracts.PathAddressing.posix,
  ).relativeTo(workRoot);
  if (relative == null) {
    throw StateError('manifest path is outside workRoot: $path');
  }
  return relative;
}
