import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('parses PACKAGE string form', () {
    final parsed = parseSkillPackInstall([
      {'PACKAGE': 'https://cdn.example.com/pdf.zip'},
    ]);
    final step = parsed.single as PackageInstruction;
    expect(step.url, 'https://cdn.example.com/pdf.zip');
    expect(step.optional, isFalse);
  });

  test('parses PACKAGE object form with optional', () {
    final parsed = parseSkillPackInstall([
      {
        'PACKAGE': {
          'url': 'https://cdn.example.com/pdf.zip',
          'sha256': 'abc',
          'id': 'skillHub:pdf',
          'version': '1.2.0',
          'registryId': 'skillHub',
          'slug': 'pdf',
        },
        'optional': true,
      },
    ]);
    final step = parsed.single as PackageInstruction;
    expect(step.sha256, 'abc');
    expect(step.id, 'skillHub:pdf');
    expect(step.version, '1.2.0');
    expect(step.registryId, 'skillHub');
    expect(step.slug, 'pdf');
    expect(step.optional, isTrue);
  });

  test('PACKAGE round-trips through DiscoverableSkill JSON', () {
    const step = PackageInstruction(
      url: 'https://cdn.example.com/pdf.zip',
      id: 'skillHub:pdf',
      version: '1.2.0',
      registryId: 'skillHub',
      slug: 'pdf',
    );
    const d = DiscoverableSkill(
      key: 'skillHub:pdf',
      name: 'pdf',
      description: '',
      directory: '',
      repoOwner: '',
      repoName: '',
      repoBranch: '',
      install: [step],
    );
    final back = DiscoverableSkill.fromJson(d.toJson());
    final restored = back.install!.single as PackageInstruction;
    expect(restored, step);
  });

  test('rejects unknown PACKAGE object keys', () {
    expect(
      () => parseSkillPackInstall([
        {
          'PACKAGE': {'url': 'https://x', 'nope': 1},
        },
      ]),
      throwsFormatException,
    );
  });
}
