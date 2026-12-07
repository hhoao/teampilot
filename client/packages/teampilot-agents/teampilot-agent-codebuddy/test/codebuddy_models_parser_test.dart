import 'package:teampilot_agent_codebuddy/teampilot_agent_codebuddy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses session/new models into ids, names and effort levels', () {
    final snapshot = parseCodebuddyModelsResponse(<String, Object?>{
      'sessionId': 's-1',
      'models': <String, Object?>{
        'currentModelId': 'hy3',
        'availableModels': <Object?>[
          <String, Object?>{
            'modelId': 'hy3',
            'name': 'Hy3',
            'description': 'x0.00 credits',
            '_meta': <String, Object?>{
              'effortOptions': <Object?>[
                <String, Object?>{'value': 'low', 'name': 'Low'},
                <String, Object?>{'value': 'high', 'name': 'High'},
              ],
            },
          },
          <String, Object?>{'modelId': 'glm-5.3', 'name': 'GLM-5.3'},
          <String, Object?>{
            'modelId': 'deepseek-v4-pro',
            'name': 'DeepSeek-V4-Pro',
            '_meta': <String, Object?>{'credits': 'x0.51 credits'},
          },
          <String, Object?>{'modelId': '   '},
          'junk',
        ],
      },
    });

    expect(snapshot, isNotNull);
    expect(snapshot!.modelIds, ['hy3', 'glm-5.3', 'deepseek-v4-pro']);
    expect(snapshot.defaultModelId, 'hy3');
    expect(snapshot.names, {
      'hy3': 'Hy3',
      'glm-5.3': 'GLM-5.3',
      'deepseek-v4-pro': 'DeepSeek-V4-Pro',
    });
    expect(snapshot.effortOptions, {
      'hy3': ['low', 'high'],
    });
    expect(snapshot.descriptions, isEmpty);
    expect(snapshot.credits, {
      'hy3': 'x0.00 credits',
      'deepseek-v4-pro': 'x0.51 credits',
    });
  });

  test('parses the session config options from the same answer', () {
    final snapshot = parseCodebuddyModelsResponse(<String, Object?>{
      'models': <String, Object?>{
        'currentModelId': 'hy3',
        'availableModels': <Object?>[
          <String, Object?>{'modelId': 'hy3'},
        ],
      },
      'configOptions': <Object?>[
        <String, Object?>{
          'id': 'thought_level',
          'name': 'Deep Thinking',
          'type': 'select',
          'category': 'thought_level',
          'currentValue': 'enabled',
          'options': <Object?>[
            <String, Object?>{'value': 'low', 'name': 'Low'},
            <String, Object?>{'value': 'high', 'name': 'High'},
          ],
        },
        <String, Object?>{
          'id': 'sandbox',
          'name': 'Sandbox',
          'type': 'select',
          'currentValue': 'false',
          'options': <Object?>[
            <String, Object?>{'value': 'true', 'name': 'Sandbox Environment'},
            <String, Object?>{'value': 'false', 'name': 'Local Environment'},
          ],
        },
        <String, Object?>{
          'id': 'multitask',
          'name': 'Multitask',
          'type': 'boolean',
          'currentValue': false,
        },
        <String, Object?>{
          'id': 'verbosity',
          'name': 'Verbosity',
          'type': 'select',
          'currentValue': 'normal',
          'options': <Object?>[
            <String, Object?>{'value': 'normal', 'name': 'Normal'},
          ],
        },
        <String, Object?>{'name': 'no id'},
      ],
    });

    expect(snapshot, isNotNull);
    expect(snapshot!.configOptions.map((option) => option.id), [
      'thought_level',
      'sandbox',
      'multitask',
    ], reason: 'a select with one choice has nothing to render');
    final thought = snapshot.configOptions.first;
    expect(thought.category, 'thought_level');
    expect(thought.currentValue, 'enabled');
    expect(thought.choices.map((choice) => choice.value), ['low', 'high']);
    expect(snapshot.configOptions.last.isBoolean, isTrue);
    expect(snapshot.configOptions.last.currentBoolean, isFalse);
  });

  test('a cached entry without config options is unknown, not empty', () {
    final legacy = CodebuddyModelsCacheEntry.fromJson(<String, Object?>{
      'fetchedAtMs': 1,
      'modelIds': <Object?>['hy3'],
    });
    expect(legacy.configOptions, isNull);

    final entry = CodebuddyModelsCacheEntry(
      fetchedAtMs: 2,
      modelIds: const ['hy3'],
      configOptions: const [
        CodebuddyConfigOptionSnapshot(
          id: 'sandbox',
          name: 'Sandbox',
          type: 'boolean',
          currentBoolean: false,
        ),
      ],
    );
    final restored = CodebuddyModelsCacheEntry.fromJson(entry.toJson());
    expect(restored.configOptions, entry.configOptions);
  });

  test('returns null when the result carries no models', () {
    expect(parseCodebuddyModelsResponse(null), isNull);
    expect(parseCodebuddyModelsResponse(<String, Object?>{}), isNull);
    expect(
      parseCodebuddyModelsResponse(<String, Object?>{
        'models': <String, Object?>{'availableModels': <Object?>[]},
      }),
      isNull,
    );
  });
}
