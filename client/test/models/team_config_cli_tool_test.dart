// client/test/models/team_config_cli_tool_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/agent_identity.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';

void main() {
  test('CliTool has a gemini value that parses round-trip', () {
    expect(CliTool.gemini.value, 'gemini');
    expect(CliTool.tryParse('gemini'), CliTool.gemini);
    expect(CliTool.tryParse('GEMINI'), CliTool.gemini);
    expect(CliTool.tryParse('not-a-cli'), isNull);
  });

  test('CliTool has a codebuddy value that parses round-trip', () {
    expect(CliTool.codebuddy.value, 'codebuddy');
    expect(CliTool.tryParse('codebuddy'), CliTool.codebuddy);
    expect(CliTool.tryParse('CodeBuddy'), CliTool.codebuddy);
  });

  test('CliTool has an antigravity value that parses round-trip', () {
    expect(CliTool.antigravity.value, 'antigravity');
    expect(CliTool.tryParse('antigravity'), CliTool.antigravity);
    expect(CliTool.tryParse('Antigravity'), CliTool.antigravity);
  });

  test('CliTool has a qoder value that parses round-trip', () {
    expect(CliTool.qoder.value, 'qoder');
    expect(CliTool.tryParse('qoder'), CliTool.qoder);
    expect(CliTool.tryParse('Qoder'), CliTool.qoder);
  });

  test('CliTool has a qoder-cn value that parses round-trip', () {
    expect(CliTool.qoderCn.value, 'qoder-cn');
    expect(CliTool.tryParse('qoder-cn'), CliTool.qoderCn);
    expect(CliTool.tryParse('Qoder-CN'), CliTool.qoderCn);
  });

  test('CliTool has a grok value that parses round-trip', () {
    expect(CliTool.grok.value, 'grok');
    expect(CliTool.tryParse('grok'), CliTool.grok);
    expect(CliTool.tryParse('Grok'), CliTool.grok);
  });

  test('CliTool.values length is 11 after adding grok', () {
    expect(CliTool.values.length, 11);
  });

  group('double-track identity contract', () {
    // CliTool is a hand-maintained legacy enum; builtInIds is generated from
    // the agent packages. They must describe the same set of agents: a new
    // agent package without a matching enum value would otherwise be silently
    // relabelled as claude at every legacyCliOf() boundary.
    final builtIn = AppAgentRegistry.instance.builtInIds;

    test('every generated identity has a CliTool value', () {
      final enumValues = {for (final cli in CliTool.values) cli.value};
      expect(enumValues.length, CliTool.values.length);
      for (final id in builtIn) {
        expect(enumValues, contains(id.value), reason: id.value);
        expect(CliTool.tryParse(id.value)?.value, id.value, reason: id.value);
      }
    });

    test('every CliTool value is generated as a built-in identity', () {
      final generated = {for (final id in builtIn) id.value};
      expect(generated.length, builtIn.length);
      for (final cli in CliTool.values) {
        expect(generated, contains(cli.value), reason: cli.value);
      }
    });

    test('the two sets are identical and legacyCliOf is total', () {
      expect(
        {for (final cli in CliTool.values) cli.value},
        {for (final id in builtIn) id.value},
      );
      for (final id in builtIn) {
        expect(cliToolOf(id)?.value, id.value, reason: id.value);
      }
    });

    test('hard-coded length assertions stay tied to the generated source', () {
      expect(CliTool.values.length, builtIn.length);
    });

    test('decoding an unknown UI value is observable instead of silent', () {
      expect(CliTool.decode('opencode'), CliTool.opencode);
      expect(() => CliTool.decode('not-a-cli'), throwsA(isA<AssertionError>()));
      // Persisted data keeps its tolerant fallback by design.
      expect(CliTool.parse('not-a-cli'), CliTool.claude);
    });
  });
}
