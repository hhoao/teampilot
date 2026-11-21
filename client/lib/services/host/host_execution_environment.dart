import 'dart:io' show Platform;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../storage/runtime_context.dart';

export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show HostExecutionEnvironment, StorageBackendMode;

/// App-side adapter: bind the shared environment resolver to the runtime context.
HostExecutionEnvironment hostEnvironmentFromStorage(RuntimeContext ctx) {
  return HostExecutionEnvironment.resolve(
    storageMode: ctx.mode,
    isWindowsHost: Platform.isWindows,
    forceRemoteUnix: ctx.mode == StorageBackendMode.ssh,
  );
}
