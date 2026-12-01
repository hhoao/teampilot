import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show
        AddEnvironment,
        ApplyPlan,
        ApplyResult,
        ConfigOperation,
        MaterializeDirectory,
        PathAddressing,
        PlanApplyException,
        PlanBlob,
        RelativePath,
        RemovePath,
        RootedPath,
        WriteText;

import '../agent_ports.dart';

export 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show ApplyPlan, ApplyResult;

/// Runs a capability-produced plan against the plane it targets.
///
/// The host owns the executor (sandbox, journal, remote transport); agent
/// packages only describe the desired writes.
typedef AgentConfigPlanExecutor =
    Future<ApplyResult> Function(AgentWritableFileSystem fs, ApplyPlan plan);

/// Accumulates a capability's target writes as an [ApplyPlan].
///
/// Capabilities locate targets with absolute layout paths; the plan stores
/// them relative to [workRoot] so the same plan applies on any plane that
/// exposes the same root. [workRoot] is absolute by construction and every
/// target must live under it.
final class AgentConfigPlanBuilder {
  AgentConfigPlanBuilder({
    required AgentFileSystem fs,
    required String workRoot,
    this.operationPrefix = 'resource',
  }) : addressing = fs.addressing,
       _context = fs.pathContext,
       workRoot = RootedPath.inPlane(
         _normalize(fs.pathContext, workRoot),
         addressing: fs.addressing,
       );

  final RootedPath workRoot;
  final PathAddressing addressing;
  final String operationPrefix;
  final p.Context _context;
  final List<ConfigOperation> _operations = [];
  final Map<String, PlanBlob> _blobs = {};

  void writeText(String path, String content) {
    final relative = _relative(path);
    _add(
      WriteText(
        id: '$operationPrefix:write:${relative.canonical}',
        path: relative,
        blobDigest: _blobDigest(content),
      ),
    );
  }

  void removePath(String path, {bool recursive = true}) {
    final relative = _relative(path);
    _add(
      RemovePath(
        id: '$operationPrefix:remove:${relative.canonical}',
        path: relative,
        recursive: recursive,
      ),
    );
  }

  void addEnvironment(String name, String value) {
    _add(
      AddEnvironment(
        id: '$operationPrefix:env:$name',
        name: name,
        value: value,
      ),
    );
  }

  /// Links (or, when the backend cannot link, copies) an external source
  /// directory into the workRoot at [path].
  void materializeDirectory(String path, {required String source}) {
    final relative = _relative(path);
    final normalizedSource = _normalize(_context, source);
    final parts = _context.split(normalizedSource);
    if (!_context.isAbsolute(normalizedSource) ||
        parts.contains('..') ||
        parts.contains('.')) {
      throw PlanApplyException(
        'Materialize source must be an absolute dot-free path: $source',
        code: 'invalid_path',
      );
    }
    _add(
      MaterializeDirectory(
        id: '$operationPrefix:materialize:${relative.canonical}',
        path: relative,
        source: RootedPath.inPlane(normalizedSource, addressing: addressing),
      ),
    );
  }

  ApplyPlan build() => ApplyPlan(
    workRoot: workRoot,
    operations: _operations,
    blobs: _blobs.values,
  );

  void _add(ConfigOperation operation) {
    final index = _operations.indexWhere(
      (existing) => existing.id == operation.id,
    );
    if (index < 0) {
      _operations.add(operation);
    } else {
      _operations[index] = operation;
    }
  }

  String _blobDigest(String content) {
    final blob = PlanBlob.fromBytes(utf8.encode(content));
    _blobs.putIfAbsent(blob.digest, () => blob);
    return blob.digest;
  }

  RelativePath _relative(String path) {
    final normalized = _normalize(_context, path);
    if (!_context.isAbsolute(normalized)) {
      throw PlanApplyException(
        'Config plan target must be absolute: $path',
        code: 'invalid_path',
      );
    }
    // Derive the relative value from the rooted values rather than a string
    // `relative`, so "outside the root" is a construction-time failure the
    // type can express instead of a string prefix check.
    final relative = RootedPath.inPlane(
      normalized,
      addressing: addressing,
    ).relativeTo(workRoot);
    if (relative == null) {
      throw PlanApplyException(
        'Config plan target escapes workRoot: $path',
        code: 'path_escape',
      );
    }
    return relative;
  }

  /// Paths assembled with the host separator still target POSIX work planes
  /// (remote sessions staged from a Windows host); align them with [context].
  static String _normalize(p.Context context, String path) {
    if (context.style == p.Style.posix && path.contains(r'\')) {
      return path.replaceAll(r'\', '/');
    }
    return path;
  }
}
