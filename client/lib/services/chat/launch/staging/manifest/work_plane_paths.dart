import 'package:path/path.dart' as p;

import '../../../../cli/registry/config_profile/config_profile_context.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'launch_manifest_paths.dart';

export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show WorkPlanePaths, PromptPathDelegate;
export 'launch_manifest_paths.dart';

/// Launch-time work-plane helpers on [ConfigProfileLaunchContext].
extension WorkPlaneLaunchContext on ConfigProfileLaunchContext {
  p.Context get workPathContext => paths.workPathContext;

  String joinWork(
    String part1, [
    String? part2,
    String? part3,
    String? part4,
    String? part5,
  ]) => paths.joinWork(part1, part2, part3, part4, part5);

  String normalizeWork(String path) => paths.normalizeWork(path);
}

/// Normalizes a path before direct SFTP / work-fs writes (non-manifest).
Future<void> writeWorkString(
  AgentWritableFileSystem workFs,
  String path,
  String content,
) async {
  await workFs.writeString(normalizeWorkPath(workFs, path), content);
}

Future<void> writeWorkBytes(
  AgentWritableFileSystem workFs,
  String path,
  List<int> bytes,
) async {
  await workFs.writeBytes(normalizeWorkPath(workFs, path), bytes);
}

Future<void> ensureWorkDir(AgentWritableFileSystem workFs, String path) async {
  await workFs.ensureDir(normalizeWorkPath(workFs, path));
}
