import '../chat/launch/config_profile_context.dart';

bool configProfileCrossMachine(
  ConfigProfilePaths catalog,
  ConfigProfilePaths work,
) => catalog.basePath != work.basePath;
