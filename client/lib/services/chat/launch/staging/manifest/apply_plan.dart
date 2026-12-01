import 'package:crypto/crypto.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show PathAddressing, RelativePath, RootedPath, SymlinkTarget;

/// Version 2 differs from 1 only in how paths are spelled: the JSON shape is
/// unchanged, but every path is now a value emitted in its own plane's
/// canonical form (`C:/x` becomes `C:\x`, a tree entry `a\b` becomes `a/b`).
/// A stored plan's bytes can therefore differ without its operations having
/// changed, and a version bump is how this repo says "rebuild stored plans" —
/// the gate rejects the stale one instead of silently re-spelling it.
const applyPlanProtocolVersion = 2;
const applyPlanInlineLimitBytes = 4096;

/// `0600`: owner read/write only (credential files).
const int applyPlanPrivateFileMode = 0x180;

String contentSha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

void assertApplyPath({required RootedPath path, required RootedPath workRoot}) {
  // Containment is a value question now: NUL and `..` cannot be spelled into a
  // [RootedPath], so there is nothing left to re-check here.
  if (workRoot.contains(path)) return;
  // Windows CLI runtime homes live under LOCALAPPDATA (MAX_PATH junctions),
  // outside the session tree. Apply-plan still has to populate them.
  if (isCliRuntimeHomePath(path)) return;
  throw StateError('path escapes workRoot');
}

/// `%LOCALAPPDATA%/com.hhoa.teampilot/cli-runtime-homes/{tool}/{hash}/home`.
bool isCliRuntimeHomePath(RootedPath path) =>
    path.segments.contains(WindowsCliRuntimeJunction.runtimeHomesDirName);

sealed class ApplyOp {
  Map<String, Object?> toJson();
}

final class ApplyEnsureDir extends ApplyOp {
  ApplyEnsureDir(this.path);

  final RootedPath path;

  @override
  Map<String, Object?> toJson() => {'op': 'ensureDir', 'path': path.canonical};
}

final class ApplyRemove extends ApplyOp {
  ApplyRemove(this.path);

  final RootedPath path;

  @override
  Map<String, Object?> toJson() => {'op': 'remove', 'path': path.canonical};
}

final class ApplyRename extends ApplyOp {
  ApplyRename({required this.from, required this.to});

  final RootedPath from;
  final RootedPath to;

  @override
  Map<String, Object?> toJson() => {
    'op': 'rename',
    'from': from.canonical,
    'to': to.canonical,
  };
}

final class ApplySymlink extends ApplyOp {
  ApplySymlink({required this.linkPath, required this.target});

  final RootedPath linkPath;

  /// The link body. Not joined to the plan's workRoot: the OS resolves it
  /// relative to the link's own directory, or absolutely.
  final SymlinkTarget target;

  @override
  Map<String, Object?> toJson() => {
    'op': 'symlink',
    'linkPath': linkPath.canonical,
    'target': target.canonical,
  };
}

final class ApplyWriteInline extends ApplyOp {
  ApplyWriteInline({required this.path, required this.content, this.mode});

  final RootedPath path;
  final String content;
  final int? mode;

  @override
  Map<String, Object?> toJson() => {
    'op': 'writeInline',
    'path': path.canonical,
    'content': content,
    if (mode != null) 'mode': mode,
  };
}

final class ApplyWriteBlob extends ApplyOp {
  ApplyWriteBlob({required this.path, required this.sha256, this.mode});

  final RootedPath path;
  final String sha256;
  final int? mode;

  @override
  Map<String, Object?> toJson() => {
    'op': 'writeBlob',
    'path': path.canonical,
    'sha256': sha256,
    if (mode != null) 'mode': mode,
  };
}

final class ApplyCopyFile extends ApplyOp {
  ApplyCopyFile({required this.source, required this.destination, this.mode});

  /// Existing file on the work machine itself (same host as the destination).
  final RootedPath source;
  final RootedPath destination;
  final int? mode;

  @override
  Map<String, Object?> toJson() => {
    'op': 'copyFile',
    'source': source.canonical,
    'destination': destination.canonical,
    if (mode != null) 'mode': mode,
  };
}

final class ApplyCopyTree extends ApplyOp {
  ApplyCopyTree({required this.source, required this.destination});

  /// Existing directory on the work machine itself.
  final RootedPath source;
  final RootedPath destination;

  @override
  Map<String, Object?> toJson() => {
    'op': 'copyTree',
    'source': source.canonical,
    'destination': destination.canonical,
  };
}

final class ApplyTree extends ApplyOp {
  ApplyTree({required this.dest, required this.entries});

  final RootedPath dest;
  final List<ApplyTreeEntry> entries;

  @override
  Map<String, Object?> toJson() => {
    'op': 'tree',
    'dest': dest.canonical,
    'entries': entries.map((e) => e.toJson()).toList(),
  };
}

final class ApplyTreeEntry {
  const ApplyTreeEntry({required this.rel, required this.sha256, this.mode});

  /// Relative to [ApplyTree.dest], so it cannot name a root or climb out.
  final RelativePath rel;
  final String sha256;
  final int? mode;

  Map<String, Object?> toJson() => {
    'rel': rel.canonical,
    'sha256': sha256,
    if (mode != null) 'mode': mode,
  };

  factory ApplyTreeEntry.fromJson(
    Map<String, Object?> json, {
    required PathAddressing addressing,
  }) {
    return ApplyTreeEntry(
      rel: RelativePath.parse(json['rel']! as String, addressing: addressing),
      sha256: json['sha256']! as String,
      mode: json['mode'] as int?,
    );
  }
}

final class ApplyPlan {
  const ApplyPlan({
    required this.workRoot,
    required this.ops,
    this.protocolVersion = applyPlanProtocolVersion,
  });

  final int protocolVersion;
  final RootedPath workRoot;
  final List<ApplyOp> ops;

  Map<String, Object?> toJson() => {
    'protocolVersion': protocolVersion,
    'workRoot': workRoot.canonical,
    'ops': ops.map((op) => op.toJson()).toList(),
  };

  /// Decodes a stored plan, reading every path on [addressing].
  ///
  /// Addressing is a parameter, not an inference: the JSON says how a path was
  /// spelled, never which plane owns it, and the plane is the filesystem's
  /// answer to give.
  factory ApplyPlan.fromJson(
    Map<String, Object?> json, {
    required PathAddressing addressing,
  }) {
    final version = json['protocolVersion'] as int?;
    if (version == null || version != applyPlanProtocolVersion) {
      throw StateError('unsupported protocolVersion');
    }
    final rawOps = json['ops'] as List<Object?>? ?? const [];
    return ApplyPlan(
      workRoot: RootedPath.inPlane(
        json['workRoot']! as String,
        addressing: addressing,
      ),
      ops: [
        for (final raw in rawOps)
          ApplyPlan.opFromJson(
            raw! as Map<String, Object?>,
            addressing: addressing,
          ),
      ],
    );
  }

  static ApplyOp opFromJson(
    Map<String, Object?> json, {
    required PathAddressing addressing,
  }) {
    RootedPath rooted(String key) =>
        RootedPath.inPlane(json[key]! as String, addressing: addressing);
    switch (json['op'] as String?) {
      case 'ensureDir':
        return ApplyEnsureDir(rooted('path'));
      case 'remove':
        return ApplyRemove(rooted('path'));
      case 'rename':
        return ApplyRename(from: rooted('from'), to: rooted('to'));
      case 'symlink':
        return ApplySymlink(
          linkPath: rooted('linkPath'),
          target: SymlinkTarget.parse(
            json['target']! as String,
            addressing: addressing,
          ),
        );
      case 'writeInline':
        return ApplyWriteInline(
          path: rooted('path'),
          content: json['content']! as String,
          mode: json['mode'] as int?,
        );
      case 'writeBlob':
        return ApplyWriteBlob(
          path: rooted('path'),
          sha256: json['sha256']! as String,
          mode: json['mode'] as int?,
        );
      case 'copyFile':
        return ApplyCopyFile(
          source: rooted('source'),
          destination: rooted('destination'),
          mode: json['mode'] as int?,
        );
      case 'copyTree':
        return ApplyCopyTree(
          source: rooted('source'),
          destination: rooted('destination'),
        );
      case 'tree':
        final rawEntries = json['entries'] as List<Object?>? ?? const [];
        return ApplyTree(
          dest: rooted('dest'),
          entries: [
            for (final raw in rawEntries)
              ApplyTreeEntry.fromJson(
                raw! as Map<String, Object?>,
                addressing: addressing,
              ),
          ],
        );
      default:
        throw StateError('unknown op: ${json['op']}');
    }
  }
}
