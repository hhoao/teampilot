import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('package origin round-trips and drives source label', () {
    const origin = SkillOrigin.package(
      registryId: 'skillHub',
      slug: 'pdf',
      version: '1.2.0',
    );
    final skill = Skill(
      id: 'skillHub:pdf',
      name: 'PDF',
      description: '',
      directory: 'skillHub-pdf',
      origin: origin,
      installedAt: 1,
      updatedAt: 2,
    );
    final back = Skill.fromJson(skill.toJson());
    expect(back.origin?.kind, SkillOriginKind.package);
    expect(back.origin?.registryId, 'skillHub');
    expect(back.origin?.slug, 'pdf');
    expect(back.origin?.version, '1.2.0');
    expect(back.source, 'skillHub/pdf');
  });

  test('legacy skill without origin infers git, else local', () {
    final git = Skill.fromJson({
      'id': 'o/r:dir',
      'name': 'n',
      'directory': 'dir',
      'repoOwner': 'o',
      'repoName': 'r',
      'repoBranch': 'main',
      'installedAt': 1,
      'updatedAt': 1,
    });
    expect(git.effectiveOrigin?.kind, SkillOriginKind.git);
    expect(git.source, 'o/r');

    final local = Skill.fromJson({
      'id': 'local:x',
      'name': 'x',
      'directory': 'x',
      'installedAt': 1,
      'updatedAt': 1,
    });
    expect(local.effectiveOrigin, isNull);
    expect(local.source, 'local');
  });

  test('skill equality includes origin', () {
    Skill skillWith(SkillOrigin? origin) => Skill(
      id: 'skillHub:pdf',
      name: 'PDF',
      description: '',
      directory: 'skillHub-pdf',
      origin: origin,
      installedAt: 1,
      updatedAt: 2,
    );

    const packageOrigin = SkillOrigin.package(
      registryId: 'skillHub',
      slug: 'pdf',
      version: '1.2.0',
    );
    expect(skillWith(packageOrigin), skillWith(packageOrigin));
    expect(skillWith(packageOrigin).hashCode, skillWith(packageOrigin).hashCode);
    expect(skillWith(packageOrigin), isNot(skillWith(const SkillOrigin.git())));
    expect(skillWith(packageOrigin), isNot(skillWith(null)));
  });
}
