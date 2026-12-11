import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:teampilot/models/registry_skill_entry.dart';
import 'package:teampilot/models/skill_registry_source.dart';
import 'package:teampilot/services/skill/marketplace/skill_marketplace_source.dart';
import 'package:teampilot/services/skill/package/skill_package_archive.dart';
import 'package:teampilot/services/skill/registry/skill_registry_source.dart';
import 'package:teampilot/services/skill/registry/skillhub_registry_source.dart';

SkillHubRegistrySource _source(MockClient client, {String? token}) =>
    SkillHubRegistrySource(
      SkillRegistrySourceConfig(
        id: 'skillHub',
        kind: SkillRegistryKind.api,
        label: 'SkillHub',
        protocol: SkillRegistryProtocol.skillhub,
        baseUrl: 'https://skill.example.com',
        apiToken: token,
      ),
      client: client,
    );

void main() {
  test('search maps items to package entries and paginates by page', () async {
    final requests = <http.Request>[];
    final client = MockClient((req) async {
      requests.add(req);
      return http.Response(
        json.encode({
          'items': [
            {
              'slug': 'pdf',
              'displayName': 'PDF Toolkit',
              'summary': 'work with pdfs',
              'stats': {'installs': 12},
              'updatedAt': '2026-12-01T00:00:00Z',
              'latestVersion': {'version': '1.3.0'},
            },
          ],
          'nextCursor': 'c2',
        }),
        200,
      );
    });
    final page = await _source(
      client,
      token: 'secret',
    ).search(const SkillRegistryQuery(query: 'pdf', page: 2, limit: 10));
    final url = requests.single.url;
    expect(url.path, '/api/v1/skills');
    expect(url.queryParameters['query'], 'pdf');
    expect(url.queryParameters['page'], '2');
    expect(url.queryParameters['limit'], '10');
    expect(requests.single.headers['Authorization'], 'Bearer secret');

    final entry = page.entries.single;
    expect(entry.key, 'skillHub:pdf');
    expect(entry.name, 'PDF Toolkit');
    expect(entry.detailUrl, 'https://skill.example.com/skills/pdf');
    expect(entry.metrics.adoptionCount, 12);
    final spec = entry.install as PackageSpec;
    expect(spec.registryId, 'skillHub');
    expect(spec.slug, 'pdf');
    expect(spec.version, '1.3.0');
    expect(page.hasNext, isTrue);
  });

  test('resolvePackage returns archive plan', () async {
    final client = MockClient(
      (req) async => http.Response(
        json.encode({
          'ok': true,
          'slug': 'pdf',
          'installKind': 'archive',
          'archive': {
            'version': '1.3.0',
            'downloadUrl': 'https://cdn.example.com/pdf-1.3.0.zip',
          },
        }),
        200,
      ),
    );
    final plan = await _source(client).resolvePackage('pdf');
    expect(plan.version, '1.3.0');
    expect(plan.downloadUrl, 'https://cdn.example.com/pdf-1.3.0.zip');
  });

  test('401 surfaces MarketplaceAuthException', () async {
    final client = MockClient((_) async => http.Response('no', 401));
    await expectLater(
      _source(client).search(const SkillRegistryQuery()),
      throwsA(isA<MarketplaceAuthException>()),
    );
  });

  test('401 resolve surfaces authRequired', () async {
    final client = MockClient((_) async => http.Response('no', 401));
    await expectLater(
      _source(client).resolvePackage('restricted'),
      throwsA(
        isA<SkillPackageException>().having(
          (e) => e.code,
          'code',
          SkillPackageErrorCode.authRequired,
        ),
      ),
    );
  });

  test('404 resolve surfaces resolveFailed', () async {
    final client = MockClient((_) async => http.Response('no', 404));
    await expectLater(
      _source(client).resolvePackage('missing'),
      throwsA(
        isA<SkillPackageException>().having(
          (e) => e.code,
          'code',
          SkillPackageErrorCode.resolveFailed,
        ),
      ),
    );
  });
}
