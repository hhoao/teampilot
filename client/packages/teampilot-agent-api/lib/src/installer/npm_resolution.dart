import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../installer/installer_types.dart';

/// Node/npm bootstrap outcomes. Pure data so a package-level installer can
/// pattern-match them without the app's node bootstrap implementation.
sealed class LocalNpmResolution {
  const LocalNpmResolution();
}

final class LocalNpmFound extends LocalNpmResolution {
  const LocalNpmFound(this.npmPath);
  final String npmPath;
}

final class LocalNpmBootstrapped extends LocalNpmResolution {
  const LocalNpmBootstrapped();
}

final class LocalNpmBootstrapFailed extends LocalNpmResolution {
  const LocalNpmBootstrapFailed(this.result);
  final CliInstallerCommandResult result;
}

sealed class RemoteNpmResolution {
  const RemoteNpmResolution();
}

final class RemoteNpmFound extends RemoteNpmResolution {
  const RemoteNpmFound(this.npmCommand);
  final String npmCommand;
}

final class RemoteNpmBootstrapFailed extends RemoteNpmResolution {
  const RemoteNpmBootstrapFailed(this.result);
  final CliInstallerCommandResult result;
}
