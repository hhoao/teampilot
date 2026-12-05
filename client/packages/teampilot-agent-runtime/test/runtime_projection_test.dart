import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    as contracts;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    hide RuntimeEventIngress;
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import 'support/runtime_event_test_support.dart';

void main() {
  test(
    'sequence is monotonic and duplicate or older envelopes are ignored',
    () {
      final initial = RuntimeProjectionState();
      final first = _reduce(initial, 2, const contracts.TextDelta('hello'));
      final duplicate = _reduce(first, 2, const contracts.TextDelta('other'));
      final older = _reduce(first, 1, const contracts.TextDelta('old'));

      expect(first.sequence, 2);
      expect(duplicate, same(first));
      expect(older, same(first));
    },
  );

  test('text advances only the envelope cursor, not derived content', () {
    final before = _reduce(
      RuntimeProjectionState(),
      1,
      const contracts.SessionStarted(nativeSessionId: 'native'),
    );
    final after = _reduce(before, 2, const contracts.TextDelta('secret'));

    expect(after.sequence, 2);
    expect(after.copyWithoutSequence(), before.copyWithoutSequence());
    expect(after.toString(), isNot(contains('secret')));
  });

  test('session lifecycle drives presence and clears interaction on end', () {
    final interaction = _interaction(contracts.SeatInteractionKind.permission);
    var state = _reduce(
      RuntimeProjectionState(),
      1,
      contracts.PermissionRequested(interaction),
    );
    state = _reduce(state, 2, const contracts.SessionStarted());
    state = _reduce(state, 3, const contracts.SessionEnded(reason: 'closed'));

    expect(state.sessionStarted, isTrue);
    expect(state.sessionEnded, isTrue);
    expect(state.presence, ProjectionPresence.ended);
    expect(state.pendingInteraction, isNull);
    expect(state.attention, ProjectionAttention.none);
  });

  test(
    'turn and acknowledgement events derive delivery and terminal state',
    () {
      var state = _reduce(
        RuntimeProjectionState(),
        1,
        const contracts.PromptAcknowledged(deliveryId: 'd1'),
      );
      expect(state.delivery, contracts.PromptDeliveryState.acknowledged);

      state = _reduce(state, 2, const contracts.TurnStarted(deliveryId: 'd1'));
      expect(state.turn, TurnState.running);
      expect(state.delivery, contracts.PromptDeliveryState.running);
      expect(state.activeDeliveryId, 'd1');

      state = _reduce(
        state,
        3,
        const contracts.TurnCompleted(deliveryId: 'd1'),
      );
      expect(state.turn, TurnState.completed);
      expect(state.delivery, contracts.PromptDeliveryState.completed);

      state = _reduce(state, 4, const contracts.TurnStarted(deliveryId: 'd2'));
      state = _reduce(
        state,
        5,
        const contracts.TurnCancelled(deliveryId: 'd2'),
      );
      expect(state.turn, TurnState.cancelled);
      expect(state.delivery, contracts.PromptDeliveryState.completed);

      state = _reduce(state, 6, const contracts.TurnStarted(deliveryId: 'd3'));
      state = _reduce(
        state,
        7,
        const contracts.TurnFailed(deliveryId: 'd3', message: 'boom'),
      );
      expect(state.turn, TurnState.failed);
      expect(state.delivery, contracts.PromptDeliveryState.failed);
    },
  );

  test(
    'late terminal and acknowledgement events do not switch active turn',
    () {
      final state = _reduce(
        RuntimeProjectionState(),
        1,
        const contracts.TurnStarted(deliveryId: 'current'),
      );
      final terminal = _reduce(
        state,
        2,
        const contracts.TurnCompleted(deliveryId: 'stale'),
      );
      final acknowledged = _reduce(
        state,
        3,
        const contracts.PromptAcknowledged(deliveryId: 'stale'),
      );

      expect(terminal.turn, TurnState.running);
      expect(terminal.activeDeliveryId, 'current');
      expect(acknowledged.activeDeliveryId, 'current');
      expect(acknowledged.delivery, contracts.PromptDeliveryState.running);
    },
  );

  test('tool snapshots replace by id and completion preserves identity', () {
    const first = contracts.ToolCallSnapshot(
      id: 'tool-1',
      name: 'write',
      title: 'old title',
      status: contracts.ToolCallStatus.running,
      inputText: 'old input',
    );
    const replacement = contracts.ToolCallSnapshot(
      id: 'tool-1',
      name: 'read',
      status: contracts.ToolCallStatus.pending,
    );
    var state = _reduce(
      RuntimeProjectionState(),
      1,
      const contracts.ToolStarted(first),
    );
    state = _reduce(state, 2, const contracts.ToolUpdated(replacement));
    state = _reduce(
      state,
      3,
      const contracts.ToolCompleted(toolCallId: 'tool-1', result: 'done'),
    );

    expect(state.tools, hasLength(1));
    expect(
      state.tools['tool-1'],
      const contracts.ToolCallSnapshot(
        id: 'tool-1',
        name: 'read',
        status: contracts.ToolCallStatus.completed,
        outputText: 'done',
      ),
    );
  });

  test('tool completion snapshots replace or create complete tools', () {
    const previous = contracts.ToolCallSnapshot(
      id: 'tool-1',
      name: 'read',
      title: 'Old title',
      status: contracts.ToolCallStatus.running,
      inputText: 'old input',
      outputText: 'partial',
    );
    const completed = contracts.ToolCallSnapshot(
      id: 'tool-1',
      name: 'execute',
      title: 'New title',
      status: contracts.ToolCallStatus.completed,
      inputText: 'new input',
      outputText: 'done',
    );
    const unseen = contracts.ToolCallSnapshot(
      id: 'tool-2',
      name: 'read',
      status: contracts.ToolCallStatus.completed,
      outputText: 'done',
    );
    var state = _reduce(
      RuntimeProjectionState(),
      1,
      const contracts.ToolStarted(previous),
    );
    state = _reduce(
      state,
      2,
      const contracts.ToolCompleted(
        toolCallId: 'tool-1',
        result: 'done',
        snapshot: completed,
      ),
    );
    state = _reduce(
      state,
      3,
      const contracts.ToolCompleted(
        toolCallId: 'tool-2',
        result: 'done',
        snapshot: unseen,
      ),
    );

    expect(state.tools, {'tool-1': completed, 'tool-2': unseen});
  });

  test('unknown tool completion does not invent a tool snapshot', () {
    final state = _reduce(
      RuntimeProjectionState(),
      1,
      const contracts.ToolCompleted(toolCallId: 'missing', result: 'x'),
    );

    expect(state.sequence, 1);
    expect(state.tools, isEmpty);
  });

  test('usage is replaced as a whole and never accumulated', () {
    final first = contracts.UsageSnapshot(
      inputTokens: 10,
      outputTokens: 4,
      totalTokens: 14,
      cost: 1.5,
      currency: 'USD',
    );
    final second = contracts.UsageSnapshot(outputTokens: 7);
    var state = _reduce(
      RuntimeProjectionState(),
      1,
      contracts.UsageUpdated(first),
    );
    state = _reduce(state, 2, contracts.UsageUpdated(second));

    expect(state.usage, second);
    expect(state.usage!.inputTokens, isNull);
    expect(state.usage!.totalTokens, isNull);
    expect(state.usage!.cost, isNull);
  });

  test('typed resolution clears only the matching pending interaction', () {
    const permission = contracts.SeatInteraction(
      id: 'permission-1',
      kind: contracts.SeatInteractionKind.permission,
      title: 'Allow?',
      options: [],
    );
    const question = contracts.SeatInteraction(
      id: 'question-1',
      kind: contracts.SeatInteractionKind.question,
      title: 'Continue?',
      options: [],
    );
    var state = _reduce(
      RuntimeProjectionState(),
      1,
      const contracts.PermissionRequested(permission),
    );
    final mismatched = _reduce(
      state,
      2,
      const contracts.InteractionResolved(interactionId: 'question-1'),
    );
    expect(mismatched.pendingInteraction, permission);
    expect(mismatched.attention, ProjectionAttention.permission);
    expect(mismatched.sequence, 2);

    state = _reduce(
      mismatched,
      3,
      const contracts.InteractionResolved(
        interactionId: 'permission-1',
        response: contracts.SeatInteractionResponse(
          interactionId: 'permission-1',
          payload: {'optionId': 'allow'},
        ),
      ),
    );
    expect(state.pendingInteraction, isNull);
    expect(state.attention, ProjectionAttention.none);
    expect(state.sequence, 3);

    final empty = _reduce(
      state,
      4,
      const contracts.InteractionResolved(interactionId: 'missing'),
    );
    expect(empty.pendingInteraction, isNull);
    expect(empty.attention, ProjectionAttention.none);

    state = _reduce(state, 5, const contracts.QuestionRequested(question));
    state = _reduce(
      state,
      6,
      const contracts.InteractionResolved(interactionId: 'permission-1'),
    );
    expect(state.pendingInteraction, question);
    expect(state.attention, ProjectionAttention.question);
    state = _reduce(
      state,
      7,
      const contracts.InteractionResolved(interactionId: 'question-1'),
    );
    expect(state.pendingInteraction, isNull);
    expect(state.attention, ProjectionAttention.none);

    final duplicate = _reduce(
      state,
      7,
      const contracts.QuestionRequested(question),
    );
    expect(duplicate, same(state));
    expect(duplicate.pendingInteraction, isNull);
  });

  test('permission question and auth set attention; terminal clears it', () {
    final permission = _interaction(contracts.SeatInteractionKind.permission);
    final question = _interaction(contracts.SeatInteractionKind.question);
    var state = _reduce(
      RuntimeProjectionState(),
      1,
      contracts.PermissionRequested(permission),
    );
    expect(state.attention, ProjectionAttention.permission);
    expect(state.pendingInteraction, permission);

    state = _reduce(state, 2, contracts.QuestionRequested(question));
    expect(state.attention, ProjectionAttention.question);
    expect(state.pendingInteraction, question);

    state = _reduce(state, 3, const contracts.AuthRequired('login'));
    expect(state.attention, ProjectionAttention.auth);

    state = _reduce(state, 4, const contracts.TurnStarted(deliveryId: 'd1'));
    expect(state.attention, ProjectionAttention.none);
    expect(state.pendingInteraction, isNull);
  });

  test('auth attention survives a failed turn until a new turn starts', () {
    var state = _reduce(
      RuntimeProjectionState(),
      1,
      const contracts.AuthRequired('login'),
    );
    state = _reduce(
      state,
      2,
      const contracts.TurnFailed(deliveryId: 'd1', message: 'auth required'),
    );

    expect(state.attention, ProjectionAttention.auth);
    expect(state.turn, TurnState.failed);
    state = _reduce(state, 3, const contracts.TurnStarted(deliveryId: 'd2'));
    expect(state.attention, ProjectionAttention.none);
  });

  test('background work is replaced with an immutable list', () {
    const first = contracts.BackgroundWorkItem(
      id: 'bg-1',
      label: 'old',
      status: contracts.BackgroundWorkStatus.running,
    );
    const second = contracts.BackgroundWorkItem(
      id: 'bg-2',
      label: 'new',
      status: contracts.BackgroundWorkStatus.pending,
    );
    var state = _reduce(
      RuntimeProjectionState(),
      1,
      contracts.BackgroundWorkChanged([first]),
    );
    state = _reduce(state, 2, contracts.BackgroundWorkChanged([second]));

    expect(state.backgroundWork, [second]);
    expect(() => state.backgroundWork.add(first), throwsUnsupportedError);
    expect(() => state.tools['x'] = firstTool, throwsUnsupportedError);
  });

  test('initial maps cannot be mutated through their source', () {
    final tools = {'tool-1': firstTool};
    final background = [firstBackground];
    final state = RuntimeProjectionState(
      tools: tools,
      backgroundWork: background,
    );
    tools.clear();
    background.clear();

    expect(state.tools, hasLength(1));
    expect(state.backgroundWork, hasLength(1));
  });
}

RuntimeProjectionState _reduce(
  RuntimeProjectionState state,
  int sequence,
  contracts.AgentEvent payload,
) => RuntimeProjection.reduce(
  state,
  testEnvelope(
    const EventSeatRef(sessionId: 's', memberId: 'm'),
    sequence,
    payload,
  ),
);

contracts.SeatInteraction _interaction(contracts.SeatInteractionKind kind) =>
    contracts.SeatInteraction(
      id: 'interaction-1',
      kind: kind,
      title: 'Choose',
      options: const [],
    );

const firstTool = contracts.ToolCallSnapshot(
  id: 'tool-1',
  name: 'tool',
  status: contracts.ToolCallStatus.pending,
);

const firstBackground = contracts.BackgroundWorkItem(
  id: 'bg-1',
  label: 'background',
  status: contracts.BackgroundWorkStatus.pending,
);

extension _WithoutSequence on RuntimeProjectionState {
  RuntimeProjectionState copyWithoutSequence() => RuntimeProjectionState(
    sessionStarted: sessionStarted,
    sessionEnded: sessionEnded,
    turn: turn,
    activeDeliveryId: activeDeliveryId,
    delivery: delivery,
    pendingInteraction: pendingInteraction,
    usage: usage,
    tools: tools,
    backgroundWork: backgroundWork,
    attention: attention,
    presence: presence,
  );
}
