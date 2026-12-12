import 'package:collection/collection.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../cli/agent_capability_catalog.dart';
import 'storage_path_rules.dart';

/// Builds the per-tool spec map from the catalog's cleanup capabilities.
///
/// Every registered agent becomes an entry; a CLI without a
/// [SessionCleanupCapability] declares no paths and is therefore never
/// touched by the storage page.
Map<String, ToolStorageSpec> storageSpecsFor(AgentCapabilityCatalog catalog) =>
    {
      for (final definition in catalog.all)
        definition.id.value: () {
          final cleanup = definition.capabilities
              .whereType<SessionCleanupCapability>()
              .firstOrNull;
          return ToolStorageSpec(
            logPaths: cleanup?.disposableLogPaths ?? const [],
            cachePaths: cleanup?.disposableCachePaths ?? const [],
            protectedPaths: cleanup?.protectedRuntimePaths ?? const [],
          );
        }(),
    };
