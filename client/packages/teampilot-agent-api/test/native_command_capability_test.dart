import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('NativeCommand insertText and acceptsArgument', () {
    const withArg = NativeCommand(
      name: 'goal',
      description: NativeCommandDescription.goal,
      argumentHint: '<objective>',
    );
    const withoutArg = NativeCommand(
      name: 'help',
      description: NativeCommandDescription.help,
    );
    expect(withArg.acceptsArgument, isTrue);
    expect(withArg.insertText, '/goal ');
    expect(withoutArg.acceptsArgument, isFalse);
    expect(withoutArg.insertText, '/help');
  });

  test('NativeCommandDescription exposes stable search terms', () {
    expect(
      NativeCommandDescription.goal.searchTerms,
      'durable objective long-running work',
    );
  });

  test('NativeCommandCapability is an AgentCapability', () {
    expect(_Impl(), isA<AgentCapability>());
  });
}

final class _Impl implements NativeCommandCapability {
  @override
  List<NativeCommand> get commands => const [];
}
