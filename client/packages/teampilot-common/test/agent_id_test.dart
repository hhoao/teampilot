import 'package:test/test.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  group('AgentId', () {
    test('equal values are equal and hash equally', () {
      expect(const AgentId('claude'), equals(const AgentId('claude')));
      expect(
        const AgentId('claude').hashCode,
        const AgentId('claude').hashCode,
      );
    });

    test('different values are not equal', () {
      expect(const AgentId('claude'), isNot(const AgentId('codex')));
    });

    test('fromJson accepts lower-case ids, digits, dash and underscore', () {
      expect(AgentId.fromJson('claude').value, 'claude');
      expect(AgentId.fromJson('my_agent-2').value, 'my_agent-2');
    });

    test('fromJson rejects null, empty, upper-case, spaces and dots', () {
      for (final raw in <Object?>[null, '', 'Claude', 'has space', 'a.b']) {
        expect(
          () => AgentId.fromJson(raw),
          throwsFormatException,
          reason: 'raw=$raw',
        );
      }
    });

    test('toJson round-trips', () {
      expect(
        AgentId.fromJson(const AgentId('claude').toJson()).value,
        'claude',
      );
    });

    test('isValid reflects the same rule', () {
      expect(const AgentId('claude').isValid, isTrue);
      expect(const AgentId('Claude').isValid, isFalse);
      expect(const AgentId('').isValid, isFalse);
    });
  });
}
