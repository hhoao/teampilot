import 'package:equatable/equatable.dart';

import 'path_convention.dart';
import 'path_value.dart';
import 'symlink_target.dart';

/// One step of a config plan.
///
/// Every operation path is relative to `ApplyPlan.workRoot`; the type is what
/// says so. An absolute or escaping path is rejected when the value is built,
/// not when the plan is applied.
sealed class ConfigOperation extends Equatable {
  const ConfigOperation({required this.id});

  final String id;
}

final class WriteJson extends ConfigOperation {
  const WriteJson({
    required super.id,
    required this.path,
    required this.blobDigest,
    this.mode,
  });

  final RelativePath path;
  final String blobDigest;
  final int? mode;

  @override
  List<Object?> get props => [id, path, blobDigest, mode];
}

final class MergeJson extends ConfigOperation {
  const MergeJson({
    required super.id,
    required this.path,
    required this.blobDigest,
    this.mode,
  });

  final RelativePath path;
  final String blobDigest;
  final int? mode;

  @override
  List<Object?> get props => [id, path, blobDigest, mode];
}

final class WriteToml extends ConfigOperation {
  const WriteToml({
    required super.id,
    required this.path,
    required this.blobDigest,
    this.mode,
  });

  final RelativePath path;
  final String blobDigest;
  final int? mode;

  @override
  List<Object?> get props => [id, path, blobDigest, mode];
}

final class MergeToml extends ConfigOperation {
  const MergeToml({
    required super.id,
    required this.path,
    required this.blobDigest,
    this.mode,
  });

  final RelativePath path;
  final String blobDigest;
  final int? mode;

  @override
  List<Object?> get props => [id, path, blobDigest, mode];
}

final class WriteText extends ConfigOperation {
  const WriteText({
    required super.id,
    required this.path,
    required this.blobDigest,
    this.mode,
  });

  final RelativePath path;
  final String blobDigest;
  final int? mode;

  @override
  List<Object?> get props => [id, path, blobDigest, mode];
}

final class WriteBytes extends ConfigOperation {
  const WriteBytes({
    required super.id,
    required this.path,
    required this.blobDigest,
    this.mode,
  });

  final RelativePath path;
  final String blobDigest;
  final int? mode;

  @override
  List<Object?> get props => [id, path, blobDigest, mode];
}

final class LinkDirectory extends ConfigOperation {
  const LinkDirectory({
    required super.id,
    required this.path,
    required this.target,
  });

  final RelativePath path;
  final RelativePath target;

  @override
  List<Object?> get props => [id, path, target];
}

/// Materializes an external host directory at [path].
///
/// Unlike [LinkDirectory], [source] is an absolute path outside the plan
/// workRoot (e.g. the shared skills install root). The interpreter prefers a
/// symbolic link and falls back to a recursive copy when the backend cannot
/// create links.
final class MaterializeDirectory extends ConfigOperation {
  const MaterializeDirectory({
    required super.id,
    required this.path,
    required this.source,
  });

  final RelativePath path;
  final RootedPath source;

  @override
  List<Object?> get props => [id, path, source];
}

final class EnsureDirectory extends ConfigOperation {
  const EnsureDirectory({required super.id, required this.path});

  final RelativePath path;

  @override
  List<Object?> get props => [id, path];
}

final class RenamePath extends ConfigOperation {
  const RenamePath({required super.id, required this.from, required this.to});

  final RelativePath from;
  final RelativePath to;

  @override
  List<Object?> get props => [id, from, to];
}

final class SymlinkPath extends ConfigOperation {
  const SymlinkPath({
    required super.id,
    required this.path,
    required this.target,
  });

  final RelativePath path;

  /// The link body. Deliberately not a [RelativePath]: the OS resolves it
  /// relative to the link's own directory or absolutely, and only the type can
  /// say which the producer meant.
  final SymlinkTarget target;

  @override
  List<Object?> get props => [id, path, target];
}

final class CopyFile extends ConfigOperation {
  const CopyFile({
    required super.id,
    required this.source,
    required this.path,
    this.mode,
  });

  final RootedPath source;
  final RelativePath path;
  final int? mode;

  @override
  List<Object?> get props => [id, source, path, mode];
}

final class CopyDirectory extends ConfigOperation {
  CopyDirectory({
    required super.id,
    required this.source,
    required this.path,
    List<String> excludedSegments = const [],
  }) : excludedSegments = List<String>.unmodifiable(excludedSegments);

  final RootedPath source;
  final RelativePath path;
  final List<String> excludedSegments;

  @override
  List<Object?> get props => [id, source, path, excludedSegments];
}

final class RemovePath extends ConfigOperation {
  const RemovePath({
    required super.id,
    required this.path,
    this.recursive = true,
  });

  final RelativePath path;
  final bool recursive;

  @override
  List<Object?> get props => [id, path, recursive];
}

final class WriteScript extends ConfigOperation {
  const WriteScript({
    required super.id,
    required this.path,
    required this.blobDigest,
  });

  final RelativePath path;
  final String blobDigest;

  @override
  List<Object?> get props => [id, path, blobDigest];
}

final class AddEnvironment extends ConfigOperation {
  const AddEnvironment({
    required super.id,
    required this.name,
    required this.value,
  });

  final String name;
  final String value;

  @override
  List<Object?> get props => [id, name, value];
}

final class RunArtifactStep extends ConfigOperation {
  RunArtifactStep({
    required super.id,
    required this.stepId,
    required this.idempotencyKey,
    Map<String, String> arguments = const {},
    Map<String, String> environment = const {},
  }) : arguments = Map<String, String>.unmodifiable(arguments),
       environment = Map<String, String>.unmodifiable(environment);

  final String stepId;
  final String idempotencyKey;
  final Map<String, String> arguments;
  final Map<String, String> environment;

  @override
  List<Object?> get props => [
    id,
    stepId,
    idempotencyKey,
    arguments,
    environment,
  ];
}

abstract final class ConfigOperationCodec {
  static Map<String, Object?> toJson(ConfigOperation operation) =>
      switch (operation) {
        WriteJson(:final id, :final path, :final blobDigest, :final mode) => {
          'op': 'writeJson',
          'id': id,
          'path': path.canonical,
          'blob': blobDigest,
          if (mode != null) 'mode': mode,
        },
        MergeJson(:final id, :final path, :final blobDigest, :final mode) => {
          'op': 'mergeJson',
          'id': id,
          'path': path.canonical,
          'blob': blobDigest,
          if (mode != null) 'mode': mode,
        },
        WriteToml(:final id, :final path, :final blobDigest, :final mode) => {
          'op': 'writeToml',
          'id': id,
          'path': path.canonical,
          'blob': blobDigest,
          if (mode != null) 'mode': mode,
        },
        MergeToml(:final id, :final path, :final blobDigest, :final mode) => {
          'op': 'mergeToml',
          'id': id,
          'path': path.canonical,
          'blob': blobDigest,
          if (mode != null) 'mode': mode,
        },
        WriteText(:final id, :final path, :final blobDigest, :final mode) => {
          'op': 'writeText',
          'id': id,
          'path': path.canonical,
          'blob': blobDigest,
          if (mode != null) 'mode': mode,
        },
        WriteBytes(:final id, :final path, :final blobDigest, :final mode) => {
          'op': 'writeBytes',
          'id': id,
          'path': path.canonical,
          'blob': blobDigest,
          if (mode != null) 'mode': mode,
        },
        LinkDirectory(:final id, :final path, :final target) => {
          'op': 'linkDirectory',
          'id': id,
          'path': path.canonical,
          'target': target.canonical,
        },
        MaterializeDirectory(:final id, :final path, :final source) => {
          'op': 'materializeDirectory',
          'id': id,
          'path': path.canonical,
          'source': source.canonical,
        },
        EnsureDirectory(:final id, :final path) => {
          'op': 'ensureDirectory',
          'id': id,
          'path': path.canonical,
        },
        RenamePath(:final id, :final from, :final to) => {
          'op': 'renamePath',
          'id': id,
          'from': from.canonical,
          'to': to.canonical,
        },
        SymlinkPath(:final id, :final path, :final target) => {
          'op': 'symlinkPath',
          'id': id,
          'path': path.canonical,
          'target': target.canonical,
        },
        CopyFile(:final id, :final source, :final path, :final mode) => {
          'op': 'copyFile',
          'id': id,
          'source': source.canonical,
          'path': path.canonical,
          if (mode != null) 'mode': mode,
        },
        CopyDirectory(
          :final id,
          :final source,
          :final path,
          :final excludedSegments,
        ) =>
          {
            'op': 'copyDirectory',
            'id': id,
            'source': source.canonical,
            'path': path.canonical,
            if (excludedSegments.isNotEmpty)
              'excludedSegments': excludedSegments,
          },
        RemovePath(:final id, :final path, :final recursive) => {
          'op': 'removePath',
          'id': id,
          'path': path.canonical,
          'recursive': recursive,
        },
        WriteScript(:final id, :final path, :final blobDigest) => {
          'op': 'writeScript',
          'id': id,
          'path': path.canonical,
          'blob': blobDigest,
        },
        AddEnvironment(:final id, :final name, :final value) => {
          'op': 'addEnvironment',
          'id': id,
          'name': name,
          'value': value,
        },
        RunArtifactStep(
          :final id,
          :final stepId,
          :final idempotencyKey,
          :final arguments,
          :final environment,
        ) =>
          {
            'op': 'runArtifactStep',
            'id': id,
            'stepId': stepId,
            'idempotencyKey': idempotencyKey,
            'arguments': arguments,
            'environment': environment,
          },
      };

  static ConfigOperation fromJson(
    Map<String, Object?> json, {
    required PathAddressing addressing,
  }) {
    final id = json['id']! as String;
    final blob = json['blob'] as String?;
    final mode = json['mode'] as int?;
    return switch (json['op']) {
      'writeJson' => WriteJson(
        id: id,
        path: _relative(json, 'path', addressing),
        blobDigest: blob!,
        mode: mode,
      ),
      'mergeJson' => MergeJson(
        id: id,
        path: _relative(json, 'path', addressing),
        blobDigest: blob!,
        mode: mode,
      ),
      'writeToml' => WriteToml(
        id: id,
        path: _relative(json, 'path', addressing),
        blobDigest: blob!,
        mode: mode,
      ),
      'mergeToml' => MergeToml(
        id: id,
        path: _relative(json, 'path', addressing),
        blobDigest: blob!,
        mode: mode,
      ),
      'writeText' => WriteText(
        id: id,
        path: _relative(json, 'path', addressing),
        blobDigest: blob!,
        mode: mode,
      ),
      'writeBytes' => WriteBytes(
        id: id,
        path: _relative(json, 'path', addressing),
        blobDigest: blob!,
        mode: mode,
      ),
      'linkDirectory' => LinkDirectory(
        id: id,
        path: _relative(json, 'path', addressing),
        target: _relative(json, 'target', addressing),
      ),
      'materializeDirectory' => MaterializeDirectory(
        id: id,
        path: _relative(json, 'path', addressing),
        source: _rooted(json, 'source', addressing),
      ),
      'ensureDirectory' => EnsureDirectory(
        id: id,
        path: _relative(json, 'path', addressing),
      ),
      'renamePath' => RenamePath(
        id: id,
        from: _relative(json, 'from', addressing),
        to: _relative(json, 'to', addressing),
      ),
      'symlinkPath' => SymlinkPath(
        id: id,
        path: _relative(json, 'path', addressing),
        target: SymlinkTarget.parse(
          json['target']! as String,
          addressing: addressing,
        ),
      ),
      'copyFile' => CopyFile(
        id: id,
        source: _rooted(json, 'source', addressing),
        path: _relative(json, 'path', addressing),
        mode: mode,
      ),
      'copyDirectory' => CopyDirectory(
        id: id,
        source: _rooted(json, 'source', addressing),
        path: _relative(json, 'path', addressing),
        excludedSegments: List<String>.from(
          json['excludedSegments'] as List<Object?>? ?? const [],
        ),
      ),
      'removePath' => RemovePath(
        id: id,
        path: _relative(json, 'path', addressing),
        recursive: json['recursive'] as bool? ?? true,
      ),
      'writeScript' => WriteScript(
        id: id,
        path: _relative(json, 'path', addressing),
        blobDigest: blob!,
      ),
      'addEnvironment' => AddEnvironment(
        id: id,
        name: json['name']! as String,
        value: json['value']! as String,
      ),
      'runArtifactStep' => RunArtifactStep(
        id: id,
        stepId: json['stepId']! as String,
        idempotencyKey: json['idempotencyKey']! as String,
        arguments: Map<String, String>.from(json['arguments'] as Map),
        environment: Map<String, String>.from(json['environment'] as Map),
      ),
      final op => throw FormatException('Unknown config operation: $op'),
    };
  }

  /// An operation path below the plan root; all its rules are enforced here.
  static RelativePath _relative(
    Map<String, Object?> json,
    String key,
    PathAddressing addressing,
  ) => RelativePath.parse(json[key]! as String, addressing: addressing);

  /// An external source: absolute by construction, so outside the plan root.
  static RootedPath _rooted(
    Map<String, Object?> json,
    String key,
    PathAddressing addressing,
  ) => RootedPath.inPlane(json[key]! as String, addressing: addressing);
}
