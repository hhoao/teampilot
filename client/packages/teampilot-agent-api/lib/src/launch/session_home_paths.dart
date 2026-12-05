import 'package:path/path.dart' as p;

import '../agent_ports.dart';
import '../storage/runtime_layout.dart';

/// Runtime path surface a CLI implementation needs while materializing one
/// session (config dir, member home, inherited cache).
///
/// The app's `ConfigProfilePaths` implements it directly, so a host delegate is
/// still usable as-is; packages never see the rest of the profile delegate.
abstract interface class SessionHomePaths {
  String get basePath;

  /// Runtime user home (`native` / `wsl` / `ssh`).
  String get home;

  AgentWritableFileSystem get fs;

  p.Context get pathContext;

  RuntimeLayout get layout;
}
