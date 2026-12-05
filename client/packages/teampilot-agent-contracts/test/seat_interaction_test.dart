import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('seat interaction is an immutable value object', () {
    const interaction = SeatInteraction(
      id: 'call-1',
      kind: SeatInteractionKind.permission,
      title: 'write file',
      options: [
        SeatInteractionOption(
          id: 'allow-once',
          label: 'Allow once',
          kind: SeatInteractionOptionKind.allowOnce,
        ),
      ],
    );

    expect(interaction.id, 'call-1');
    expect(interaction.kind, SeatInteractionKind.permission);
    expect(interaction.title, 'write file');
    expect(interaction.options.single.id, 'allow-once');
    expect(
      interaction.options.single.kind,
      SeatInteractionOptionKind.allowOnce,
    );
    expect(interaction.payload, isEmpty);
    expect(
      interaction,
      const SeatInteraction(
        id: 'call-1',
        kind: SeatInteractionKind.permission,
        title: 'write file',
        options: [
          SeatInteractionOption(
            id: 'allow-once',
            label: 'Allow once',
            kind: SeatInteractionOptionKind.allowOnce,
          ),
        ],
      ),
    );
  });

  test('interaction signals are typed seat signals', () {
    const interaction = SeatInteraction(
      id: 'call-2',
      kind: SeatInteractionKind.question,
      title: 'Which branch?',
      options: [],
    );
    const requested = InteractionRequestedSignal(interaction);
    const resolved = InteractionResolvedSignal(interactionId: 'call-2');

    expect(requested, isA<SeatSignal>());
    expect(resolved, isA<SeatSignal>());
    expect(requested.interaction, same(interaction));
    expect(resolved.interactionId, 'call-2');
  });
}
