import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/agent_identity.dart';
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

  test('CliTool.agentId round-trips through cliToolOf', () {
    for (final cli in CliTool.values) {
      expect(cli.agentId.value, cli.value);
      expect(cliToolOf(cli.agentId), cli);
    }
  });
}
