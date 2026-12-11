import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/registry_skill_entry.dart';
import 'package:teampilot/services/skill/marketplace/skill_marketplace_source.dart';

void main() {
  test('GitDirSpec defaults repoBranch to main', () {
    const spec = GitDirSpec(owner: 'o', repo: 'r');
    expect(spec.branch, 'main');
    const entry = RegistrySkillEntry(
      key: 'k',
      name: 'n',
      description: 'd',
      sourceLabel: 'test',
      install: spec,
    );
    expect(entry.isInstalledDirectly, isFalse);
  });

  test('isInstalledDirectly true when directory present', () {
    const entry = RegistrySkillEntry(
      key: 'k',
      name: 'n',
      description: 'd',
      sourceLabel: 'test',
      install: GitDirSpec(owner: 'o', repo: 'r', directory: 'skills/x'),
    );
    expect(entry.isInstalledDirectly, isTrue);
  });

  test('MarketplaceCapabilities.hasAnyFilter', () {
    const none = MarketplaceCapabilities();
    expect(none.hasAnyFilter, isFalse);
    const all = MarketplaceCapabilities(
      supportsCategory: true,
      supportsOccupation: true,
      supportsLanguage: true,
      supportsSortBy: true,
      categoryChoices: {'data-ai': 'Data & AI'},
      occupationChoices: {'software-developers': 'Software Developers'},
      languageChoices: ['zh', 'en'],
    );
    expect(all.hasAnyFilter, isTrue);
  });

  test('quota error key is stable', () {
    expect(marketplaceQuotaErrorKey, 'marketplace_quota_error');
  });

  test('MarketplaceQuotaException is a MarketplaceFetchException', () {
    final e = MarketplaceQuotaException('quota');
    expect(e, isA<MarketplaceFetchException>());
    expect(e.message, 'quota');
  });
}
