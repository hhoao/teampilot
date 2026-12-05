import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/l10n_aggregation.dart';

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('teampilot-l10n-');
  });

  tearDown(() {
    root.deleteSync(recursive: true);
  });

  test(
    'aggregates shared and package-owned sources deterministically',
    () async {
      _writeJson(root, 'lib/i18n/app_en.i18n.json', {'title': 'App'});
      _writeJson(root, 'lib/i18n/app_zh.i18n.json', {'title': '应用'});
      _writeJson(
        root,
        'packages/teampilot-agents/teampilot-agent-example/'
        'assets/i18n/example_en.i18n.json',
        {'displayName': 'Example'},
      );
      _writeJson(
        root,
        'packages/teampilot-agents/teampilot-agent-example/'
        'assets/i18n/example_zh.i18n.json',
        {'displayName': '示例'},
      );
      _writeJson(
        root,
        'packages/teampilot-agents/teampilot-agents-bundle/'
        'assets/i18n/ignored_en.i18n.json',
        {'ignored': 'true'},
      );

      final output = Directory('${root.path}/generated');
      final result = await aggregateI18n(
        clientRoot: root,
        outputDirectory: output,
      );

      expect(result.agentNamespaces, ['example']);
      expect(result.agentFileCount, 2);
      expect(
        output.listSync().map(
          (file) => file.path.split(Platform.pathSeparator).last,
        ),
        unorderedEquals([
          'app_en.i18n.json',
          'app_zh.i18n.json',
          'example_en.i18n.json',
          'example_zh.i18n.json',
        ]),
      );
      expect(
        jsonDecode(
          File('${output.path}/example_en.i18n.json').readAsStringSync(),
        ),
        {'displayName': 'Example'},
      );
    },
  );

  test('rejects agent translation keys missing in one locale', () async {
    _writeJson(root, 'lib/i18n/app_en.i18n.json', {'title': 'App'});
    _writeJson(root, 'lib/i18n/app_zh.i18n.json', {'title': '应用'});
    final packageI18n =
        'packages/teampilot-agents/teampilot-agent-example/assets/i18n';
    _writeJson(root, '$packageI18n/example_en.i18n.json', {
      'displayName': 'Example',
      'extra': 'Only English',
    });
    _writeJson(root, '$packageI18n/example_zh.i18n.json', {
      'displayName': '示例',
    });

    await expectLater(
      aggregateI18n(clientRoot: root),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('matching en/zh translation keys'),
        ),
      ),
    );
  });

  test('rejects placeholder drift in agent translations', () async {
    _writeJson(root, 'lib/i18n/app_en.i18n.json', {'title': 'App'});
    _writeJson(root, 'lib/i18n/app_zh.i18n.json', {'title': '应用'});
    final packageI18n =
        'packages/teampilot-agents/teampilot-agent-example/assets/i18n';
    _writeJson(root, '$packageI18n/example_en.i18n.json', {
      'loginTitle': 'Sign in to {name: String}',
    });
    _writeJson(root, '$packageI18n/example_zh.i18n.json', {
      'loginTitle': '登录 {cliName: int}',
    });

    await expectLater(
      aggregateI18n(clientRoot: root),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('mismatched placeholders for "loginTitle"'),
        ),
      ),
    );
  });

  test('rejects placeholder drift in shared feature translations', () async {
    _writeJson(root, 'lib/i18n/app_en.i18n.json', {
      'title': 'Sign in to {cliName: String}',
    });
    _writeJson(root, 'lib/i18n/app_zh.i18n.json', {
      'title': '登录 {cliName: int}',
    });
    _writeJson(root, 'packages/teampilot-agents/.keep', {});

    await expectLater(
      aggregateI18n(clientRoot: root),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('mismatched placeholders for "title"'),
        ),
      ),
    );
  });

  test('rejects duplicate namespaces across app and packages', () async {
    _writeJson(root, 'lib/i18n/example_en.i18n.json', {'title': 'App'});
    _writeJson(
      root,
      'packages/teampilot-agents/teampilot-agent-example/'
      'assets/i18n/example_en.i18n.json',
      {'displayName': 'Example'},
    );
    _writeJson(
      root,
      'packages/teampilot-agents/teampilot-agent-example/'
      'assets/i18n/example_zh.i18n.json',
      {'displayName': '示例'},
    );

    await expectLater(aggregateI18n(clientRoot: root), throwsStateError);
  });

  test('requires both locales for every agent namespace', () async {
    _writeJson(root, 'lib/i18n/app_en.i18n.json', {'title': 'App'});
    _writeJson(root, 'lib/i18n/app_zh.i18n.json', {'title': '应用'});
    _writeJson(
      root,
      'packages/teampilot-agents/teampilot-agent-example/'
      'assets/i18n/example_en.i18n.json',
      {'displayName': 'Example'},
    );

    await expectLater(
      aggregateI18n(clientRoot: root),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('must provide both en and zh'),
        ),
      ),
    );
  });

  test('accepts equivalent plural and parameterized locale shapes', () async {
    _writeJson(root, 'lib/i18n/app_en.i18n.json', {
      'hostsPillCount(param=count)': {
        'one': '{count: int} host',
        'other': '{count: int} hosts',
      },
    });
    _writeJson(root, 'lib/i18n/app_zh.i18n.json', {
      'hostsPillCount': '{count: int} 台主机',
    });
    _writeJson(root, 'packages/teampilot-agents/.keep', {});

    await expectLater(aggregateI18n(clientRoot: root), completes);
  });
}

void _writeJson(
  Directory root,
  String relativePath,
  Map<String, Object?> json,
) {
  final file = File('${root.path}/$relativePath');
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(json));
}
