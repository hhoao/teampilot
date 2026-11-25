import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('metadata carries presentation keys', () {
    const meta = AgentMetadata(
      displayName: 'X',
      icon: 'x.svg',
      hookSupport: {},
      providerPersistenceStrategy: 'default',
      usageCategory: 'cli',
      transport: {'pty'},
      iconKey: 'x',
      usageColor: 0xFF112233,
    );
    expect(meta.iconKey, 'x');
    expect(meta.usageColor, 0xFF112233);
  });

  test('equal metadata values compare and hash equally', () {
    const a = AgentMetadata(
      displayName: 'Fake',
      icon: 'fake.svg',
      hookSupport: {'preToolUse': {'PreToolUse'}},
      providerPersistenceStrategy: 'default',
      usageCategory: 'cli',
      transport: {'pty', 'acp'},
      iconKey: 'fake',
      usageColor: 0xFF112233,
    );
    const b = AgentMetadata(
      displayName: 'Fake',
      icon: 'fake.svg',
      hookSupport: {'preToolUse': {'PreToolUse'}},
      providerPersistenceStrategy: 'default',
      usageCategory: 'cli',
      transport: {'pty', 'acp'},
      iconKey: 'fake',
      usageColor: 0xFF112233,
    );

    expect(a, equals(b));
    expect(a.hashCode, b.hashCode);
  });

  test('different display names are not equal', () {
    const a = AgentMetadata(
      displayName: 'Fake A',
      icon: 'fake.svg',
      hookSupport: {},
      providerPersistenceStrategy: 'default',
      usageCategory: 'cli',
      transport: {'pty'},
    );
    const b = AgentMetadata(
      displayName: 'Fake B',
      icon: 'fake.svg',
      hookSupport: {},
      providerPersistenceStrategy: 'default',
      usageCategory: 'cli',
      transport: {'pty'},
    );

    expect(a, isNot(equals(b)));
  });

  test('different transport sets are not equal', () {
    const a = AgentMetadata(
      displayName: 'Fake',
      icon: 'fake.svg',
      hookSupport: {},
      providerPersistenceStrategy: 'default',
      usageCategory: 'cli',
      transport: {'pty'},
    );
    const b = AgentMetadata(
      displayName: 'Fake',
      icon: 'fake.svg',
      hookSupport: {},
      providerPersistenceStrategy: 'default',
      usageCategory: 'cli',
      transport: {'acp'},
    );

    expect(a, isNot(equals(b)));
  });
}
