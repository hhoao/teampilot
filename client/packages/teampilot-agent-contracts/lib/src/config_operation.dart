import 'package:equatable/equatable.dart';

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

  final String path;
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

  final String path;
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

  final String path;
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

  final String path;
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

  final String path;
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

  final String path;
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

  final String path;
  final String target;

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

  final String path;
  final String source;

  @override
  List<Object?> get props => [id, path, source];
}

final class EnsureDirectory extends ConfigOperation {
  const EnsureDirectory({required super.id, required this.path});

  final String path;

  @override
  List<Object?> get props => [id, path];
}

final class RenamePath extends ConfigOperation {
  const RenamePath({required super.id, required this.from, required this.to});

  final String from;
  final String to;

  @override
  List<Object?> get props => [id, from, to];
}

final class SymlinkPath extends ConfigOperation {
  const SymlinkPath({
    required super.id,
    required this.path,
    required this.target,
  });

  final String path;
  final String target;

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

  final String source;
  final String path;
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

  final String source;
  final String path;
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

  final String path;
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

  final String path;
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
