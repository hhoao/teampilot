import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('select options keep their choices and current value', () {
    final options = parseAcpConfigOptions([
      {
        'id': 'thought_level',
        'name': 'Thinking',
        'category': 'thought_level',
        'type': 'select',
        'currentValue': 'low',
        'options': [
          {'value': 'low', 'name': 'Low'},
          {'value': 'high', 'name': 'High', 'description': 'Deeper reasoning'},
        ],
      },
    ]);

    expect(options, hasLength(1));
    expect(options.single.id, 'thought_level');
    expect(options.single.category, 'thought_level');
    expect(options.single.isBoolean, isFalse);
    expect(options.single.currentValue, 'low');
    expect(options.single.choices, [
      const AcpConfigChoiceDescriptor(value: 'low', name: 'Low'),
      const AcpConfigChoiceDescriptor(
        value: 'high',
        name: 'High',
        description: 'Deeper reasoning',
      ),
    ]);
  });

  test('grouped choices are flattened into one list', () {
    final options = parseAcpConfigOptions([
      {
        'id': 'profile',
        'name': 'Profile',
        'type': 'select',
        'options': [
          {
            'groupId': 'fast',
            'name': 'Fast',
            'options': [
              {'value': 'a', 'name': 'A'},
              {'value': 'b', 'name': 'B'},
            ],
          },
          {
            'groupId': 'deep',
            'name': 'Deep',
            'options': [
              {'value': 'c', 'name': 'C'},
            ],
          },
        ],
      },
    ]);

    expect(options.single.choices.map((c) => c.value), ['a', 'b', 'c']);
  });

  test('boolean options carry the current switch state', () {
    final options = parseAcpConfigOptions([
      {
        'id': 'sandbox',
        'name': 'Sandbox',
        'type': 'boolean',
        'currentValue': true,
      },
    ]);

    expect(options.single.isBoolean, isTrue);
    expect(options.single.currentBoolean, isTrue);
    expect(options.single.choices, isEmpty);
  });

  test('a select with fewer than two choices is dropped', () {
    final options = parseAcpConfigOptions([
      {
        'id': 'lonely',
        'name': 'Lonely',
        'type': 'select',
        'options': [
          {'value': 'only', 'name': 'Only'},
        ],
      },
    ]);

    expect(options, isEmpty);
  });

  test('an option without an id is dropped', () {
    final options = parseAcpConfigOptions([
      {'name': 'Nameless', 'type': 'boolean', 'currentValue': false},
    ]);

    expect(options, isEmpty);
  });

  test('the model option is dropped: the compose chip owns it', () {
    final options = parseAcpConfigOptions([
      {
        'id': 'model',
        'name': 'Model',
        'category': 'model',
        'type': 'select',
        'options': [
          {'value': 'a', 'name': 'A'},
          {'value': 'b', 'name': 'B'},
        ],
      },
      {
        'id': 'thought_level',
        'name': 'Thinking',
        'category': 'thought_level',
        'type': 'select',
        'options': [
          {'value': 'low', 'name': 'Low'},
          {'value': 'high', 'name': 'High'},
        ],
      },
    ]);

    expect(options.map((o) => o.id), ['thought_level']);
  });

  test('a non-list payload yields no options', () {
    expect(parseAcpConfigOptions(null), isEmpty);
    expect(parseAcpConfigOptions({'id': 'x'}), isEmpty);
  });

  test('models keep the display name, window and reasoning levels', () {
    final models = parseAcpProbeModels({
      'currentModelId': 'grok-4.7',
      'availableModels': [
        {
          'modelId': 'grok-4.7',
          'name': 'Grok 4.7',
          'description': 'Latest frontier model',
          '_meta': {
            'totalContextTokens': 256000,
            'reasoningEfforts': [
              {'value': 'high', 'label': 'High'},
              {'value': 'low', 'label': 'Low'},
              {'value': 'high', 'label': 'High again'},
            ],
          },
        },
        {'modelId': 'grok-4.5', 'name': 'Grok 4.5'},
        {'modelId': 'grok-4.7', 'name': 'Duplicate'},
        {'name': 'No id'},
      ],
    });

    expect(models.map((m) => m.id), ['grok-4.7', 'grok-4.5']);
    expect(models.first.name, 'Grok 4.7');
    expect(models.first.description, 'Latest frontier model');
    expect(models.first.contextWindow, 256000);
    expect(models.first.effortLevels, ['high', 'low']);
    expect(models.last.contextWindow, isNull);
    expect(models.last.effortLevels, isEmpty);
  });

  test('a payload without availableModels yields no models', () {
    expect(parseAcpProbeModels(null), isEmpty);
    expect(parseAcpProbeModels({'currentModelId': 'x'}), isEmpty);
  });
}
