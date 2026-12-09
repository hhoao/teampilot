import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

final class _FakeIo implements LatestVersionIo {
  _FakeIo({this.npm, this.http});

  final String? npm;
  final String? http;
  String? npmPackage;
  Uri? httpUri;

  @override
  Future<String?> npmView(String package) async {
    npmPackage = package;
    return npm;
  }

  @override
  Future<String?> httpGetText(Uri uri) async {
    httpUri = uri;
    return http;
  }
}

void main() {
  test('NpmLatestVersionSource delegates to npmView', () async {
    final io = _FakeIo(npm: '2.2.0\n');
    expect(
      await const NpmLatestVersionSource('@anthropic-ai/claude-code')
          .latestVersion(io),
      '2.2.0\n',
    );
    expect(io.npmPackage, '@anthropic-ai/claude-code');
  });

  test('HttpLatestVersionSource reads the first non-empty line', () async {
    final io = _FakeIo(http: '\n  1.0.106  \nignored\n');
    final source = HttpLatestVersionSource(Uri.parse('https://x.ai/cli/stable'));
    expect(await source.latestVersion(io), '1.0.106');
    expect(io.httpUri, source.uri);
  });

  test('HttpLatestVersionSource reads a JSON field', () async {
    final io = _FakeIo(http: '{"version":"2.4.6","channel":"latest"}');
    final source = HttpLatestVersionSource(
      Uri.parse('https://opencode.ai/update/api/latest/cli/opencode'),
      jsonField: 'version',
    );
    expect(await source.latestVersion(io), '2.4.6');
    expect(io.httpUri, source.uri);
  });

  test('HttpLatestVersionSource accepts a numeric JSON leaf', () async {
    final io = _FakeIo(http: '{"latest":42}');
    final source = HttpLatestVersionSource(
      Uri.parse('https://example.test/manifest.json'),
      jsonField: 'latest',
    );
    expect(await source.latestVersion(io), '42');
  });

  test('HttpLatestVersionSource ignores non-scalar JSON leaves', () async {
    final io = _FakeIo(http: '{"latest":{"version":"1.2.3"}}');
    final source = HttpLatestVersionSource(
      Uri.parse('https://example.test/manifest.json'),
      jsonField: 'latest',
    );
    expect(await source.latestVersion(io), isNull);
  });

  test('HttpLatestVersionSource supports a dotted JSON path', () async {
    final io = _FakeIo(http: '{"release":{"version":"9.9.9"}}');
    final source = HttpLatestVersionSource(
      Uri.parse('https://example.test/manifest.json'),
      jsonField: 'release.version',
    );
    expect(await source.latestVersion(io), '9.9.9');
  });

  test('HttpLatestVersionSource returns null for malformed JSON', () async {
    final io = _FakeIo(http: 'not json');
    final source = HttpLatestVersionSource(
      Uri.parse('https://example.test/manifest.json'),
      jsonField: 'latest',
    );
    expect(await source.latestVersion(io), isNull);
  });

  test('HttpLatestVersionSource returns null when the fetch fails', () async {
    final io = _FakeIo();
    final source = HttpLatestVersionSource(Uri.parse('https://x.ai/cli/stable'));
    expect(await source.latestVersion(io), isNull);
  });

  test('FixedLatestVersionSource returns the constant', () async {
    expect(
      await const FixedLatestVersionSource('1').latestVersion(_FakeIo()),
      '1',
    );
  });

  test('DelegateLatestVersionSource calls the loader', () async {
    var calls = 0;
    final source = DelegateLatestVersionSource(() async {
      calls++;
      return '3.0.0';
    });
    expect(await source.latestVersion(_FakeIo()), '3.0.0');
    expect(calls, 1);
  });

  test('CascadeLatestVersionSource skips empty results', () async {
    final source = CascadeLatestVersionSource([
      const FixedLatestVersionSource(''),
      const FixedLatestVersionSource('4.0.0'),
      const FixedLatestVersionSource('5.0.0'),
    ]);
    expect(await source.latestVersion(_FakeIo()), '4.0.0');
  });
}
