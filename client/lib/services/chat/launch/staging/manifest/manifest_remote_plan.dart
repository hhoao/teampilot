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
        if (p.posix.normalize(path) != p.posix.normalize(plan.workRoot)) {
          operations.add(
            contracts.EnsureDirectory(id: id, path: _relative(plan, path)),
          );
        }
      case ApplyRemove(:final path):
        operations.add(
          contracts.RemovePath(id: id, path: _relative(plan, path)),
        );
      case ApplyRename(:final from, :final to):
        operations.add(
          contracts.RenamePath(
            id: id,
            from: _relative(plan, from),
            to: _relative(plan, to),
          ),
        );
      case ApplySymlink(:final linkPath, :final target):
        operations.add(
          contracts.SymlinkPath(
            id: id,
            path: _relative(plan, linkPath),
            target: target,
          ),
        );
      case ApplyWriteInline(:final path, :final content):
        final blob = contracts.PlanBlob.fromBytes(utf8.encode(content));
        blobsByDigest[blob.digest] = blob;
        operations.add(
          contracts.WriteBytes(
            id: id,
            path: _relative(plan, path),
            blobDigest: blob.digest,
          ),
        );
      case ApplyWriteBlob(:final path, :final sha256):
        await retain(sha256);
        operations.add(
          contracts.WriteBytes(
            id: id,
            path: _relative(plan, path),
            blobDigest: sha256,
            mode: op.mode,
          ),
        );
      case ApplyCopyFile(:final source, :final destination, :final mode):
        operations.add(
          contracts.CopyFile(
            id: id,
            source: source,
            path: _relative(plan, destination),
            mode: mode,
          ),
        );
      case ApplyCopyTree(:final source, :final destination):
        operations.add(
          contracts.CopyDirectory(
            id: id,
            source: source,
            path: _relative(plan, destination),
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
              path: _relative(plan, p.posix.join(dest, entry.rel)),
              blobDigest: entry.sha256,
              mode: entry.mode,
            ),
          );
        }
    }
  }
  return contracts.ApplyPlan(
    workRoot: plan.workRoot,
    pathStyle: contracts.PlanPathStyle.posix,
    operations: operations,
    blobs: blobsByDigest.values.toList(growable: false),
  );
}

String _relative(ApplyPlan plan, String path) {
  final relative = p.posix.relative(path, from: plan.workRoot);
  if (relative == '.' ||
      p.posix.isAbsolute(relative) ||
      relative == '..' ||
      p.posix.isWithin('..', relative)) {
    throw StateError('manifest path is outside workRoot: $path');
  }
  return relative;
}
