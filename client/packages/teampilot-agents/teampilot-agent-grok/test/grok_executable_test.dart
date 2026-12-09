import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_grok/teampilot_agent_grok.dart';

void main() {
  test('Grok latest version source is the official stable channel', () {
    final source = const GrokExecutableCapability().latestVersionSource;
    expect(source, isA<HttpLatestVersionSource>());
    final http = source as HttpLatestVersionSource;
    expect(http.uri.toString(), 'https://x.ai/cli/stable');
    expect(http.jsonField, isNull);
  });
}
