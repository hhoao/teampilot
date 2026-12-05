import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_doubao/src/provider/doubao_model_catalog.dart';

void main() {
  test('parseDoubaoModelList reads the same fields as the ACP adapter', () {
    final parsed = parseDoubaoModelList('''
      {
        "model_list": {
          "item_list": [
            {"modelId": "seed-b", "displayName": "Seed B"},
            "seed-a",
            {"id": "seed-b", "name": "duplicate"}
          ]
        },
        "default_model": "seed-b",
        "remembered_effort": "high"
      }
    ''');

    expect(parsed.models.map((model) => model.id), ['seed-b', 'seed-a']);
    expect(parsed.models.map((model) => model.name), ['Seed B', 'seed-a']);
    expect(parsed.defaultModel, 'seed-b');
    expect(parsed.rememberedEffort, 'high');
    expect(parseDoubaoModelList(''), const DoubaoModelList());
    expect(parseDoubaoModelList('not-json').models, isEmpty);
    expect(parseDoubaoModelList(['plain']).models.single.id, 'plain');
  });

  test('parseDoubaoModelList reads the official result.models envelope', () {
    final parsed = parseDoubaoModelList(
      '{"type":"result","subtype":"success","is_error":false,"result":'
      '{"type":"model_list","models":['
      '{"id":"9","name":"Auto","is_default":true},'
      '{"id":"seed-lite-7b","name":"豆包 2.1 Lite","is_default":false}'
      ']}}',
    );

    expect(parsed.models.map((model) => model.id), ['9', 'seed-lite-7b']);
    expect(parsed.models.map((model) => model.name), ['Auto', '豆包 2.1 Lite']);
    expect(parsed.defaultModel, '9');
    expect(
      parseDoubaoModelList(
        '{"type":"result","is_error":true,"result":{"models":[{"id":"x"}]}}',
      ).models,
      isEmpty,
    );
  });

  test('model list starts the shared service before reading models', () async {
    final calls = <List<String>>[];
    final result = await runDoubaoModelList(
      '/opt/doubao',
      const ['model', 'list', '--json'],
      start: (executable, arguments) async {
        calls.add([executable, ...arguments]);
        if (arguments.first == '--service-start') {
          return const DoubaoModelListProcessResult(
            exitCode: 7,
            stdout: 'conflict: 服务任务已在运行。请先停止现有进程，再重试。',
          );
        }
        return const DoubaoModelListProcessResult(
          exitCode: 0,
          stdout:
              '{"result":{"models":[{"id":"9","name":"Auto","is_default":true}]}}',
        );
      },
    );

    expect(calls, [
      ['/opt/doubao', '--service-start'],
      ['/opt/doubao', 'model', 'list', '--json'],
    ]);
    expect(result.exitCode, 0);
    expect(parseDoubaoModelList(result.stdout).defaultModel, '9');
  });

  test(
    'ensureLoaded runs model list and reports loading until it finishes',
    () async {
      final gate = Completer<DoubaoModelListProcessResult>();
      String? executable;
      List<String>? arguments;
      final catalog = DoubaoModelCatalog(
        runner: (bin, args) {
          executable = bin;
          arguments = args;
          return gate.future;
        },
      );
      final phases = <bool>[];
      catalog.updates.addListener(
        () => phases.add(catalog.isLoading('doubao')),
      );

      final pending = catalog.ensureLoaded(
        providerId: 'doubao',
        executable: '  /opt/doubao  ',
      );

      expect(catalog.isLoading('doubao'), isTrue);
      expect(phases, [true]);
      expect(executable, '/opt/doubao');
      expect(arguments, ['model', 'list', '--json']);
      expect(catalog.modelIdsFor('doubao'), isEmpty);

      gate.complete(
        const DoubaoModelListProcessResult(
          exitCode: 0,
          stdout: '''
          {"models":[{"value":"seed-b","label":"Seed B"},{"id":"seed-a"}],"defaultModel":"seed-b"}
        ''',
        ),
      );
      await pending;

      expect(catalog.isLoading('doubao'), isFalse);
      expect(phases, [true, false]);
      expect(catalog.modelIdsFor('doubao'), ['seed-b', 'seed-a']);
      expect(
        catalog.displayNameFor(providerId: 'doubao', modelId: 'seed-b'),
        'Seed B',
      );
      expect(
        catalog.displayNameFor(providerId: 'doubao', modelId: 'seed-a'),
        isNull,
      );
      expect(catalog.defaultModelFor('doubao'), 'seed-b');
    },
  );

  test(
    'a failed or empty model list is not cached and invents no ids',
    () async {
      var calls = 0;
      final catalog = DoubaoModelCatalog(
        runner: (executable, arguments) async {
          calls++;
          expect(executable, 'doubao');
          expect(arguments, ['model', 'list', '--json']);
          return const DoubaoModelListProcessResult(
            exitCode: 3,
            stdout: 'service_unavailable',
          );
        },
      );

      await catalog.ensureLoaded(providerId: 'doubao', executable: ' ');
      expect(catalog.modelIdsFor('doubao'), isEmpty);
      expect(catalog.isLoading('doubao'), isFalse);

      await catalog.ensureLoaded(providerId: 'doubao');
      expect(calls, 2);
    },
  );

  test('a successful model list is reused until the ttl expires', () async {
    var now = DateTime.utc(2026, 12, 2);
    var calls = 0;
    final catalog = DoubaoModelCatalog(
      cacheTtl: const Duration(minutes: 2),
      clock: () => now,
      runner: (_, _) async {
        calls++;
        return const DoubaoModelListProcessResult(
          exitCode: 0,
          stdout: '{"models":["seed-a"]}',
        );
      },
    );

    await catalog.ensureLoaded(providerId: 'doubao');
    await catalog.ensureLoaded(providerId: 'doubao');
    expect(calls, 1);
    expect(catalog.modelIdsFor('doubao'), ['seed-a']);

    now = now.add(const Duration(minutes: 2));
    await catalog.ensureLoaded(providerId: 'doubao');
    expect(calls, 2);
  });

  test('an in-flight model list is not started twice', () async {
    final gate = Completer<DoubaoModelListProcessResult>();
    var calls = 0;
    final catalog = DoubaoModelCatalog(
      runner: (_, _) {
        calls++;
        return gate.future;
      },
    );

    final first = catalog.ensureLoaded(providerId: 'doubao');
    final second = catalog.ensureLoaded(
      providerId: 'doubao',
      forceRefresh: true,
    );
    expect(calls, 1);
    gate.complete(
      const DoubaoModelListProcessResult(
        exitCode: 0,
        stdout: '{"models":["seed-a"]}',
      ),
    );
    await Future.wait([first, second]);
    expect(catalog.modelIdsFor('doubao'), ['seed-a']);
  });
}
