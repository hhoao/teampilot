import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/agent_identity.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot_common/agent_id.dart';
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

  // Persisted-data decoding must stay tolerant: a well-formed identity that
  // this build does not know is kept verbatim rather than snapped to the
  // default. `AgentId.isValid` checks the character set only, so the UI
  // decoder's assert fires on malformed values, not on unregistered ones.
  group('decode contract', () {
    const unknown = 'future-agent';

    test('keeps unknown but well-formed values verbatim', () {
      expect(
        decodeAgentId(unknown, fallback: 'claude'),
        const AgentId(unknown),
      );
      expect(tryDecodeAgentId(unknown), const AgentId(unknown));
      // The UI decoder insists the identity is a registered built-in: both an
      // unregistered and a malformed value trip the assert in debug builds.
      expect(
        () => decodeRegisteredAgentId(unknown),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => decodeRegisteredAgentId('!!'),
        throwsA(isA<AssertionError>()),
      );
    });

    test('every registered identity string decodes to itself', () {
      for (final id in AppAgentRegistry.instance.builtInIds) {
        expect(
          decodeAgentId(id.value, fallback: 'claude'),
          id,
          reason: '${id.value}: decodeAgentId must keep registered identities',
        );
        expect(
          tryDecodeAgentId(id.value)?.value,
          id.value,
          reason:
              '${id.value}: tryDecodeAgentId must keep registered identities',
        );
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
