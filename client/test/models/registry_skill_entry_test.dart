import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/registry_skill_entry.dart';
import 'package:teampilot/models/unified_skill_entry.dart';

void main() {
  test('git dir spec flags direct installs', () {
    const direct = GitDirSpec(owner: 'o', repo: 'r', directory: 'skills/x');
    const repoOnly = GitDirSpec(owner: 'o', repo: 'r');
    expect(direct.isDirect, isTrue);
    expect(direct.githubUrl, 'https://github.com/o/r');
    expect(repoOnly.isDirect, isFalse);
  });

  test('package spec key namespaces by registry id', () {
    const a = PackageSpec(registryId: 'skillHub', slug: 'pdf');
    const b = PackageSpec(registryId: 'customHub', slug: 'pdf');
    expect(a.entryKey, 'skillHub:pdf');
    expect(a.entryKey, isNot(b.entryKey));
  });

  test('unified entry dedupe key uses entry key', () {
    const entry = RegistrySkillEntry(
      key: 'o/r/dir',
      name: 'n',
      description: 'd',
      sourceLabel: 'repo',
      install: GitDirSpec(owner: 'o', repo: 'r', directory: 'dir'),
    );
    const unified = UnifiedSkillEntry(skill: entry, sourceId: 'git');
    expect(unified.dedupeKey, 'o/r/dir');
  });
}
