import 'dart:convert';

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
  // The staging plan's paths already carry the addressing of the work
  // filesystem they were projected for, so the root is forwarded as-is.
  final workRoot = plan.workRoot;

  // The plan operation path as a path below [workRoot]. A path at the root
  // itself has no relative form, and one outside it is not this plan's to
  // apply: both are the same "outside workRoot" failure the caller must not
  // paper over.
  contracts.RelativePath relative(contracts.RootedPath path) {
    final result = path.relativeTo(workRoot);
    if (result == null) {
      throw StateError('manifest path is outside workRoot: $path');
    }
    return result;
  }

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
        // operations. A path outside the root is not skipped — `relative`
        // rejects it below.
        if (path != workRoot) {
          operations.add(
            contracts.EnsureDirectory(id: id, path: relative(path)),
          );
        }
      case ApplyRemove(:final path):
        operations.add(contracts.RemovePath(id: id, path: relative(path)));
      case ApplyRename(:final from, :final to):
        operations.add(
          contracts.RenamePath(id: id, from: relative(from), to: relative(to)),
        );
      case ApplySymlink(:final linkPath, :final target):
        operations.add(
          contracts.SymlinkPath(
            id: id,
            path: relative(linkPath),
            target: target,
          ),
        );
      case ApplyWriteInline(:final path, :final content):
        final blob = contracts.PlanBlob.fromBytes(utf8.encode(content));
        blobsByDigest[blob.digest] = blob;
        operations.add(
          contracts.WriteBytes(
            id: id,
            path: relative(path),
            blobDigest: blob.digest,
          ),
        );
      case ApplyWriteBlob(:final path, :final sha256):
        await retain(sha256);
        operations.add(
          contracts.WriteBytes(
            id: id,
            path: relative(path),
            blobDigest: sha256,
            mode: op.mode,
          ),
        );
      case ApplyCopyFile(:final source, :final destination, :final mode):
        operations.add(
          contracts.CopyFile(
            id: id,
            source: source,
            path: relative(destination),
            mode: mode,
          ),
        );
      case ApplyCopyTree(:final source, :final destination):
        operations.add(
          contracts.CopyDirectory(
            id: id,
            source: source,
            path: relative(destination),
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
              path: relative(dest.child(entry.rel)),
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
