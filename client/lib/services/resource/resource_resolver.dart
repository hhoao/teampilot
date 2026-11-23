import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/models/agent_identity.dart';

import '../catalog/providers/managed_catalog_skill_provider.dart';
import '../storage/home_storage.dart';
import 'assemblers/skill_assembler.dart';
import 'providers/catalog_skill_contribution_provider.dart';
import 'providers/plugin_skill_contribution_provider.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Compatibility facade for the pre-contribution resource resolver API.
///
/// Resource selection, catalog filtering, source-path resolution, and stable
/// ordering live in providers and [SkillAssembler]. This class only delegates
/// to that pipeline and projects the neutral result back to [ResourceRef] for
/// callers that still consume the old result shape.
class ResourceResolver {
  ResourceResolver({required HomeStorage storage}) : _storage = storage;

  /// Home control-plane storage backing the always-on managed catalog skill.
  final HomeStorage _storage;

  /// Delegates one neutral skill assembly for a launch.
  Future<SkillAssemblyResult> assemble({
    required ResourceScope scope,
    required AgentIdentityRef cli,
    required ResourceCatalog catalog,
  }) {
    final providers = <SkillContributionProvider>[
      ManagedCatalogSkillProvider(storage: _storage),
      CatalogSkillContributionProvider(catalog: catalog),
      if (scope.pluginIds.any((id) => id.trim().isNotEmpty))
        PluginSkillContributionProvider(catalog: catalog),
    ];
    return const SkillAssembler().assemble(
      context: SkillProviderContext(cli: cli, scope: scope),
      providers: providers,
    );
  }

  /// Projects the delegated neutral result into the old resource-ref shape.
  Future<EffectiveResourceSet> resolve({
    required ResourceScope scope,
    required ResourceCatalog catalog,
    AgentIdentityRef cli = kDefaultAgentId,
  }) async {
    final assembled = await assemble(scope: scope, cli: cli, catalog: catalog);
    final refs = <ResourceRef>[];
    final usedNames = <String>{};
    for (final contribution in assembled.skills) {
      final artifact = contribution.artifact;
      if (artifact is! SkillDirectoryArtifact) continue;
      var linkName = targetSafeSkillLinkName(
        contribution.invocationName,
        namespace: contribution.namespace,
      );
      if (!usedNames.add(linkName)) {
        var suffix = 2;
        final base = linkName;
        while (!usedNames.add(linkName)) {
          linkName = '$base--$suffix';
          suffix++;
        }
      }
      refs.add(
        ResourceRef(
          id: contribution.id,
          linkName: linkName,
          sourceDir: artifact.sourceDirectory,
        ),
      );
    }
    return EffectiveResourceSet.immutable({ResourceKind.skill: refs});
  }
}
