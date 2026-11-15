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

    test(
      'keeps an unknown but well-formed identity (no snapshot fallback)',
      () {
        expect(
          decodeAgentId('future-agent', fallback: 'claude'),
          const AgentId('future-agent'),
        );
      },
    );
  });

  // The two decode paths intentionally disagree on a well-formed but
  // unregistered identity (design spec §50.5): the AgentId path keeps the raw
  // value, the legacy enum path collapses it to claude. This is a known cost
  // of the dual-track migration — pin it so a future "cleanup" cannot silently
  // change persisted-data semantics on one side only.
  group('double-track decode contract', () {
    const unknown = 'future-agent';

    test(
      'same unknown string diverges: AgentId keeps it, CliTool parses to claude',
      () {
        expect(
          decodeAgentId(unknown, fallback: 'claude'),
          const AgentId(unknown),
        );
        expect(tryDecodeAgentId(unknown), const AgentId(unknown));
        expect(CliTool.tryParse(unknown), isNull);
        expect(CliTool.parse(unknown), CliTool.claude);
        // The strict UI decoder is observable about the unknown value.
        expect(() => CliTool.decode(unknown), throwsA(isA<AssertionError>()));
      },
    );

    test('both paths agree on every registered identity string', () {
      for (final id in AppAgentRegistry.instance.builtInIds) {
        expect(
          decodeAgentId(id.value, fallback: 'claude'),
          id,
          reason: '${id.value}: AgentId path must keep registered identities',
        );
        expect(
          CliTool.tryParse(id.value)?.value,
          id.value,
          reason:
              '${id.value}: CliTool path must resolve registered identities',
        );
      }
    });

    test('both paths apply the same legacy aliases', () {
      for (final raw in ['qoderCn', 'qoder_cn', 'qodercn', 'QODER_CN ']) {
        expect(tryDecodeAgentId(raw), const AgentId('qoder-cn'), reason: raw);
        expect(CliTool.tryParse(raw), CliTool.qoderCn, reason: raw);
      }
    });

    test(
      'fallback applies only to missing/character-invalid values, not unknown',
      () {
        for (final raw in [null, '', '   ', '!!', 'not an id']) {
          expect(decodeAgentId(raw, fallback: 'grok'), const AgentId('grok'));
        }
        // A well-formed unknown value must NOT be snapped to the fallback.
        expect(
          decodeAgentId(unknown, fallback: 'grok'),
          const AgentId(unknown),
        );
      },
    );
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
