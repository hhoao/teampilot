import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/skill_registry_source.dart';
import 'package:teampilot/services/skill/registry/skill_registry_config_service.dart';
import 'package:teampilot/services/skill/registry/skill_registry_factory.dart';

import '../../../support/in_memory_filesystem.dart';

void main() {
  test('resolver lookup returns SkillHub only while enabled', () async {
    final cfg = SkillRegistryConfigService(storage: fakeHomeStorage());
    await cfg.save(
      SkillRegistriesConfig(
        sources: [
          SkillRegistrySourceConfig(
            id: 'skillHub',
            kind: SkillRegistryKind.api,
            label: 'SkillHub',
            protocol: SkillRegistryProtocol.skillhub,
            baseUrl: 'https://skill.example.com',
          ),
        ],
      ),
    );
    final lookup = SkillRegistryFactory.resolverLookup(cfg);
    expect(await lookup('skillHub'), isNotNull);

    await cfg.save(
      SkillRegistriesConfig(
        sources: [
          SkillRegistrySourceConfig(
            id: 'skillHub',
            kind: SkillRegistryKind.api,
            label: 'SkillHub',
            protocol: SkillRegistryProtocol.skillhub,
            baseUrl: 'https://skill.example.com',
            enabled: false,
          ),
        ],
      ),
    );
    expect(await lookup('skillHub'), isNull);
    expect(await lookup('missing'), isNull);
  });
}
