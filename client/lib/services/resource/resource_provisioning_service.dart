import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import '../io/filesystem.dart';
import '../storage/home_storage.dart';
import 'config_plan_applier.dart';
import 'resource_resolver.dart';

class ResourceProvisionResult {
  const ResourceProvisionResult({this.warnings = const []});
  final List<String> warnings;
}

/// Single launch-time entry point: resolve the effective resource set for a
/// scope, then materialize every linked-directory kind the CLI supports into
/// its leaf CONFIG_DIR. Same code for personal, native, and mixed modes.
class ResourceProvisioningService {
  ResourceProvisioningService({
    required HomeStorage storage,
    required Filesystem fs,
    required AgentCapabilityCatalog registry,
    ResourceResolver? resolver,
  }) : _fs = fs,
       _registry = registry,
       _resolver = resolver ?? ResourceResolver(storage: storage);

  final Filesystem _fs;
  final AgentCapabilityCatalog _registry;
  final ResourceResolver _resolver;

  Future<ResourceProvisionResult> provisionForLaunch({
    required ResourceScope scope,
    required AgentId cli,
    required String configDir,
    required ResourceCatalog catalog,
  }) async {
    final warnings = <String>[];

    final assembled = await _resolver.assemble(
      scope: scope,
      cli: cli,
      catalog: catalog,
    );
    warnings.addAll(assembled.warnings.map((diagnostic) => diagnostic.message));

    final skill = _registry.capability<SkillCapability>(cli);
    if (assembled.skills.isNotEmpty) {
      if (skill == null ||
          skill.skillsRepresentation !=
              ResourceRepresentation.linkedDirectory) {
        throw ResourceAssemblyException([
          ResourceAssemblyError.unsupported(
            resourceKind: ResourceContributionKind.skill,
            cli: cli,
            providerId: 'skill-capability',
            sourceId: cli.value,
            message: skill == null
                ? 'CLI does not provide a skill capability.'
                : 'CLI skill capability does not support linked-directory '
                      'materialization.',
          ),
        ]);
      }

      final planned = await skill.planSkills(
        fs: _fs,
        configDir: configDir,
        contributions: assembled.skills,
      );
      warnings.addAll(planned.errors);
      await ConfigPlanApplier(_fs).apply(planned.plan);
    }

    final plugin = _registry.capability<PluginCapability>(cli);
    if (plugin != null &&
        plugin.pluginsRepresentation ==
            ResourceRepresentation.linkedDirectory) {
      // Do not reconcile `plugins/` here: it contains decomposed plugin
      // bundles owned by PluginCapability. Only the assembled skill set above
      // is materialized by this facade.
    }
    return ResourceProvisionResult(warnings: warnings);
  }
}
