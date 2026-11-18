import 'package:path/path.dart' as p;
import 'package:teampilot_common/teampilot_common.dart';

import '../agent_ports.dart';

/// The slice of the host's config-profile paths a prompt capability needs.
///
/// The app's `ConfigProfileDelegate` implements this (its `fs` getter returns
/// the concrete `Filesystem`, which is a subtype of `AgentWritableFileSystem`),
/// so capabilities never see the host's profile I/O surface.
abstract interface class PromptPathDelegate {
  String get basePath;

  String get home;

  AgentWritableFileSystem get fs;

  p.Context get pathContext;

  String sessionToolDir(
    String workspaceId,
    String sessionId,
    String tool, {
    String? memberId,
  });
}

/// Path context for paths under a work-plane [workTeampilotRoot].
///
/// When the work plane is POSIX (remote SSH/WSL) but [readDelegate] is the
/// Windows control plane, paths must use POSIX separators so SSH flush and
/// SFTP writes land on the remote host correctly.
p.Context workPathContextFor({
  required AgentFileSystem readDelegate,
  required String workTeampilotRoot,
}) {
  final workCtx = pathContextForDataRoot(workTeampilotRoot);
  if (workCtx.style == p.Style.posix &&
      readDelegate.pathContext.style != p.Style.posix) {
    return workCtx;
  }
  return readDelegate.pathContext;
}

/// Normalizes [path] for writing on [workFs] (Windows separators → POSIX).
String normalizeWorkPath(AgentFileSystem workFs, String path) {
  if (workFs.pathContext.style == p.Style.posix && path.contains(r'\')) {
    return path.replaceAll(r'\', '/');
  }
  return path;
}

/// Joins [part1]..[part5] under the work-plane context, skipping empties.
String joinWorkPath(
  AgentFileSystem workFs,
  p.Context ctx,
  String part1, [
  String? part2,
  String? part3,
  String? part4,
  String? part5,
]) {
  var out = part1;
  for (final part in [part2, part3, part4, part5]) {
    if (part == null || part.isEmpty) continue;
    out = ctx.join(out, part);
  }
  return out;
}

/// Work-plane path helpers shared by prompt capabilities.
extension WorkPlanePaths on PromptPathDelegate {
  p.Context get workPathContext => workPathContextFor(
    readDelegate: fs,
    workTeampilotRoot: basePath,
  );

  String joinWork(
    String part1, [
    String? part2,
    String? part3,
    String? part4,
    String? part5,
  ]) => joinWorkPath(fs, workPathContext, part1, part2, part3, part4, part5);

  String normalizeWork(String path) => normalizeWorkPath(fs, path);
}

/// Normalizes launch env values that still contain Windows separators.
Map<String, String> normalizeWorkEnvironment(
  AgentFileSystem workFs,
  Map<String, String> environment,
) {
  if (workFs.pathContext.style != p.Style.posix) return environment;
  return {
    for (final entry in environment.entries)
      entry.key: entry.value.contains(r'\')
          ? normalizeWorkPath(workFs, entry.value)
          : entry.value,
  };
}
