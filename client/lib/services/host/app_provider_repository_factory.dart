import 'package:teampilot_agents_bundle/provider_persistence.dart';

import '../../repositories/app_provider_repository.dart';
import '../io/filesystem.dart';
import '../storage/home_storage.dart';

AppProviderRepository createAppProviderRepository({
  required HomeStorage storage,
  String? basePath,
  Filesystem? fs,
  required LinkedCredentialLookup? linkedCredentialLookup,
}) => AppProviderRepository(
  basePath: basePath,
  fs: fs,
  storage: storage,
  persistenceResolver: const BuiltInProviderPersistenceStrategyResolver(),
  linkedCredentialLookup: linkedCredentialLookup,
);
