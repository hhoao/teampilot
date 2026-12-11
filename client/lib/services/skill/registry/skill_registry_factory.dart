import 'package:http/http.dart' as http;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../models/skill_registry_source.dart';
import '../../../repositories/skill_repository.dart';
import '../package/skill_package_resolver.dart';
import 'api_registry_source.dart';
import 'git_repo_registry_source.dart';
import 'skill_registry_config_service.dart';
import 'skill_registry_source.dart';
import 'skillhub_registry_source.dart';

abstract final class SkillRegistryFactory {
  static List<SkillRegistrySource> build(
    SkillRegistriesConfig config, {
    required SkillRepository repository,
    http.Client? client,
  }) => [
    for (final c in config.sources)
      if (c.kind == SkillRegistryKind.api)
        c.protocol == SkillRegistryProtocol.skillhub
            ? SkillHubRegistrySource(c, client: client)
            : ApiRegistrySource(c, client: client)
      else
        GitRepoRegistrySource(
          c,
          discoverableProvider: () => repository.readCachedDiscoverable(
            SkillRepo(
              owner: c.gitOwner ?? '',
              name: c.gitName ?? '',
              branch: c.gitBranch ?? 'main',
            ),
          ),
          syncNow: () async {
            await repository.syncRepoCache(
              SkillRepo(
                owner: c.gitOwner ?? '',
                name: c.gitName ?? '',
                branch: c.gitBranch ?? 'main',
              ),
              force: true,
            );
          },
        ),
  ];

  static SkillPackageResolverLookup resolverLookup(
    SkillRegistryConfigService configService,
  ) {
    return (id) async {
      final config = await configService.load();
      final cfg = config.byId(id);
      if (cfg == null ||
          !cfg.enabled ||
          cfg.kind != SkillRegistryKind.api ||
          cfg.protocol != SkillRegistryProtocol.skillhub) {
        return null;
      }
      return SkillHubRegistrySource(cfg);
    };
  }
}
