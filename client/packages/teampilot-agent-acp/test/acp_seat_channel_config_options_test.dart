import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:test/test.dart';

import 'support/acp_seat_channel_events_support.dart';

List<Object?> _config({
  String thought = 'medium',
  bool fast = false,
  bool includeExtras = true,
}) => [
  {
    'id': 'model',
    'name': 'Model',
    'type': 'select',
    'category': 'model',
    'currentValue': 'sonnet',
    'options': [
      {'value': 'sonnet', 'name': 'Sonnet'},
      {'value': 'opus', 'name': 'Opus'},
    ],
  },
  if (includeExtras) ...[
    {
      'id': 'thought_level',
      'name': 'Thought level',
      'type': 'select',
      'category': 'thought_level',
      'currentValue': thought,
      'options': [
        {'value': 'low', 'name': 'Low'},
        {'value': 'medium', 'name': 'Medium'},
        {'value': 'high', 'name': 'High'},
      ],
    },
    {
      'id': 'fast_mode',
      'name': 'Fast mode',
      'type': 'boolean',
      'currentValue': fast,
    },
  ],
];

void main() {
  test('non-model config options are exposed and settable', () async {
    final agent = MockAgent();
    final requests = <acpd.SetSessionConfigOptionRequest>[];
    agent.connection.onRequest(
      'initialize',
      (params) async => {'protocolVersion': 1},
    );
    agent.connection.onRequest(
      'session/new',
      (params) async => {'sessionId': 'acp-1', 'configOptions': _config()},
    );
    agent.connection.onRequest('session/set_config_option', (params) async {
      final request = acpd.SetSessionConfigOptionRequest.fromJson(
        Map<String, Object?>.from(params as Map),
      );
      requests.add(request);
      return {
        'configOptions': switch (request) {
          acpd.SetBooleanConfigOption(:final value) => _config(fast: value),
          acpd.SetValueIdConfigOption(:final value) => _config(thought: value),
        },
      };
    });

    final seat = await attach(agent);

    expect(seat.configOptions.map((option) => option.id), [
      'model',
      'thought_level',
      'fast_mode',
    ]);
    final thought = seat.configOptions[1];
    expect(thought.currentValue, 'medium');
    expect(thought.options.map((choice) => choice.value), [
      'low',
      'medium',
      'high',
    ]);
    expect(seat.configOptions[2].type, 'boolean');
    expect(seat.configOptions[2].currentBoolean, isFalse);

    await seat.setConfigOption('thought_level', 'high');
    expect(requests.single, isA<acpd.SetValueIdConfigOption>());
    final select = requests.single as acpd.SetValueIdConfigOption;
    expect(select.configId, 'thought_level');
    expect(select.value, 'high');
    expect(seat.configOptions[1].currentValue, 'high');

    await seat.setBooleanConfigOption('fast_mode', true);
    expect(requests.last, isA<acpd.SetBooleanConfigOption>());
    expect(
      (requests.last as acpd.SetBooleanConfigOption).configId,
      'fast_mode',
    );
    expect((requests.last as acpd.SetBooleanConfigOption).value, isTrue);
    expect(seat.configOptions[2].currentBoolean, isTrue);
  });

  test('an unknown or mistyped option is rejected without a request', () async {
    final agent = MockAgent();
    var calls = 0;
    agent.connection.onRequest(
      'initialize',
      (params) async => {'protocolVersion': 1},
    );
    agent.connection.onRequest(
      'session/new',
      (params) async => {'sessionId': 'acp-1', 'configOptions': _config()},
    );
    agent.connection.onRequest('session/set_config_option', (params) async {
      calls++;
      return {'configOptions': _config()};
    });

    final seat = await attach(agent);

    await expectLater(seat.setConfigOption('nope', 'high'), throwsStateError);
    await expectLater(
      seat.setBooleanConfigOption('thought_level', true),
      throwsArgumentError,
    );
    await expectLater(
      seat.setConfigOption('fast_mode', 'true'),
      throwsArgumentError,
    );
    await expectLater(
      seat.setConfigOption('thought_level', 'nope'),
      throwsArgumentError,
    );
    expect(calls, 0);
  });

  test('an agent without config options refuses a set', () async {
    final agent = MockAgent();
    agent.connection.onRequest(
      'initialize',
      (params) async => {'protocolVersion': 1},
    );
    agent.connection.onRequest(
      'session/new',
      (params) async => {
        'sessionId': 'acp-1',
        'configOptions': _config(includeExtras: false),
      },
    );

    final seat = await attach(agent);

    expect(seat.configOptions.map((option) => option.id), ['model']);
    await expectLater(
      seat.setConfigOption('thought_level', 'high'),
      throwsStateError,
    );
  });
}
