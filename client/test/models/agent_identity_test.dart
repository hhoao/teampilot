import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/agent_identity.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  group('tryDecodeAgentId', () {
    test('accepts plain, padded and upper-case identity strings', () {
      expect(tryDecodeAgentId('claude'), const AgentId('claude'));
      expect(tryDecodeAgentId('  Cursor '), const AgentId('cursor'));
      expect(tryDecodeAgentId('qoder-cn'), const AgentId('qoder-cn'));
    });

    test('rejects empty, null and malformed values', () {
      expect(tryDecodeAgentId(null), isNull);
      expect(tryDecodeAgentId(''), isNull);
      expect(tryDecodeAgentId('   '), isNull);
      expect(tryDecodeAgentId('not an id'), isNull);
    });
  });

  group('decodeAgentId', () {
    test('falls back for missing or malformed values', () {
      expect(decodeAgentId(null, fallback: 'claude'), const AgentId('claude'));
      expect(decodeAgentId('!!', fallback: 'grok'), const AgentId('grok'));
    });

    test('keeps an unknown but well-formed identity (no snapshot fallback)', () {
      expect(
        decodeAgentId('future-agent', fallback: 'claude'),
        const AgentId('future-agent'),
      );
    });
  });

  test('every built-in identity round-trips through cliToolOf', () {
    for (final id in AppAgentRegistry.instance.builtInIds) {
      final tool = cliToolOf(id);
      expect(tool, isNotNull, reason: '${id.value} has no CliTool counterpart');
      expect(tool!.agentId, id);
      expect(legacyCliOf(id), tool);
    }
  });

  test('bridging an unknown identity trips the debug assert', () {
    expect(
      () => legacyCliOf(const AgentId('future-agent')),
      throwsA(isA<AssertionError>()),
    );
  });

  group('legacy identity aliases', () {
    test('qoder-cn spellings from older builds still resolve', () {
      for (final raw in [
        'qoderCn',
        'qoder_cn',
        'qodercn',
        'QODER_CN ',
        ' qoder-cn ',
      ]) {
        expect(tryDecodeAgentId(raw), const AgentId('qoder-cn'), reason: raw);
        expect(CliTool.tryParse(raw), CliTool.qoderCn, reason: raw);
      }
    });

    test('every alias points at a registered built-in identity', () {
      final builtIn = {
        for (final id in AppAgentRegistry.instance.builtInIds) id.value,
      };
      for (final entry in kLegacyAgentIdAliases.entries) {
        expect(builtIn, contains(entry.value), reason: entry.key);
        expect(tryDecodeAgentId(entry.key)?.value, entry.value);
      }
    });
  });
}
