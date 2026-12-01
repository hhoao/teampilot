import 'package:equatable/equatable.dart';

enum WorkTargetKind { local, ssh, wsl, container }

/// Where a seat runs: the work root, the config root, and the plane kind.
///
/// It deliberately carries **no** path convention. Addressing belongs to the
/// [`AgentFileSystem`] the seat runs on, and the process dialect belongs to the
/// shell that will spawn it; neither can be asserted by whoever builds this
/// value. Layers that need a convention ask the filesystem
/// ([`AgentFileSystem.addressing`]) or the resolved [`PathDialect`].
final class WorkTargetRef extends Equatable {
  WorkTargetRef({
    required this.id,
    required this.kind,
    required this.path,
    this.profileId,
    this.executable,
    this.configDirectory,
    Map<String, String>? environment,
  }) : environment = Map<String, String>.unmodifiable(environment ?? const {});

  final String id;
  final WorkTargetKind kind;
  final String path;
  final String? profileId;
  final String? executable;
  final String? configDirectory;
  final Map<String, String> environment;

  bool get isRemote => kind != WorkTargetKind.local;

  @override
  List<Object?> get props => [
    id,
    kind,
    path,
    profileId,
    executable,
    configDirectory,
    environment,
  ];
}

final class NativeSessionHandle extends Equatable {
  const NativeSessionHandle(this.value);

  final String value;

  @override
  List<Object?> get props => [value];
}
