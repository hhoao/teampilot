/// Script execution dialect for hook files and inline installer scripts.
enum HostScriptDialect { bash, powershell }

extension HostScriptDialectX on HostScriptDialect {
  String get scriptExtension => switch (this) {
    HostScriptDialect.bash => '.sh',
    HostScriptDialect.powershell => '.ps1',
  };
}

/// The slice of the host script runner that hook renderers need.
///
/// The app's `HostScriptRunner` implements it; keeping the interface this small
/// means an agent package can render hook config without importing the host's
/// installer types.
abstract interface class HookScriptHost {
  HostScriptDialect get dialect;

  String hookFileName(String baseName);

  String escapePath(String path);

  /// The CLI-native `command` string that runs [scriptPath].
  String commandStringForScriptFile(String scriptPath);
}
