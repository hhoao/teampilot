import 'package:equatable/equatable.dart';
import 'apply_plan.dart';

enum WorkTargetKind { local, ssh, wsl, container }

final class WorkTargetRef extends Equatable {
  WorkTargetRef({
    required this.id,
    required this.kind,
    required this.path,
    required this.pathStyle,
    this.profileId,
    this.executable,
    this.configDirectory,
    Map<String, String>? environment,
  }) : environment = Map<String, String>.unmodifiable(environment ?? const {});

  final String id;
  final WorkTargetKind kind;
  final String path;
  final PlanPathStyle pathStyle;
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
    pathStyle,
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

enum LaunchSecurityPolicy { fullAccess, ask }
