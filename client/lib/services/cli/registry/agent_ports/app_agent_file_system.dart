import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../../io/filesystem.dart';

/// Adapts the real host [Filesystem] into the [AgentFileSystem] port so an
/// AgentContext built by the app can inject a working filesystem into agent
/// packages (Spec 1/1B-4, §18.8(c) first port implementation).
final class AppAgentFileSystem implements AgentFileSystem {
  const AppAgentFileSystem(this._fs);

  final Filesystem _fs;

  @override
  String joinAll(Iterable<String> parts) => _fs.pathContext.joinAll(parts);

  @override
  Future<AgentFileStat> stat(String path) async {
    final result = await _fs.stat(path);
    return AgentFileStat(exists: result.exists, mtime: result.mtime);
  }

  @override
  Future<String?> readString(String path) => _fs.readString(path);
}
