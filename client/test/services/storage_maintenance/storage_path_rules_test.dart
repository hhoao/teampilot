import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/storage_maintenance/storage_path_rules.dart';
import 'package:teampilot/services/storage_maintenance/storage_usage_models.dart';

const _rules = StoragePathRules(
  tools: {
    'codebuddy': ToolStorageSpec(
      logPaths: ['logs'],
      cachePaths: ['cache'],
      protectedPaths: ['projects'],
    ),
    'opencode': ToolStorageSpec(cachePaths: ['cache', 'node_modules']),
    'codex': ToolStorageSpec(
      logPaths: ['logs'],
      cachePaths: ['cache', '.tmp/plugins'],
    ),
    'guard': ToolStorageSpec(
      cachePaths: ['cached'],
      protectedPaths: ['cached/keep'],
    ),
  },
);

void main() {
  test('matches a declared log path anywhere below the tool dir', () {
    expect(
      _rules.classify('runtime/codebuddy/logs/x/y.log'),
      StorageCategory.runtimeLogs,
    );
    expect(
      _rules.classify('runtime/codebuddy/logs'),
      StorageCategory.runtimeLogs,
    );
  });

  test('a sibling tool that declares nothing is never cleaned', () {
    expect(_rules.classify('runtime/other/logs/x'), isNull);
  });

  test('a cache path does not make an unrelated file disposable', () {
    expect(_rules.classify('runtime/opencode/package.json'), isNull);
  });

  test('protected paths win over a matching cache path', () {
    expect(_rules.classify('runtime/guard/cached/keep/file'), isNull);
    // The cache parent itself is still disposable.
    expect(
      _rules.classify('runtime/guard/cached/scratch'),
      StorageCategory.cliCaches,
    );
  });

  test('a protected project tree is never matched', () {
    expect(_rules.classify('runtime/codebuddy/projects/abc'), isNull);
    expect(_rules.classify('runtime/codebuddy/projects/abc/logs'), isNull);
  });

  test('paths directly under runtime are not tool-scoped', () {
    expect(_rules.classify('runtime/acp-transcript.jsonl'), isNull);
    expect(_rules.classify('runtime/foo.log'), isNull);
  });

  test('matches a declared cache path and its descendants', () {
    expect(
      _rules.classify('runtime/codex/.tmp/plugins/x'),
      StorageCategory.cliCaches,
    );
    expect(
      _rules.classify('runtime/codex/cache/nested/file'),
      StorageCategory.cliCaches,
    );
  });

  test('any .log file under a declared tool dir is a runtime log', () {
    expect(
      _rules.classify('runtime/codex/other/foo.log'),
      StorageCategory.runtimeLogs,
    );
    expect(
      _rules.classify('runtime/codebuddy/foo.log'),
      StorageCategory.runtimeLogs,
    );
  });

  test('an unknown tool is never cleaned', () {
    expect(_rules.classify('runtime/mystery/logs/x.log'), isNull);
  });

  test('never classifies paths outside a runtime tree', () {
    expect(_rules.classify('bus/mail/a.jsonl'), isNull);
    expect(_rules.classify('rewind/personal/objects/00/ab'), isNull);
    expect(_rules.classify('session.json'), isNull);
  });

  test('handles windows separators', () {
    expect(
      _rules.classify(r'runtime\codebuddy\logs\a.log'),
      StorageCategory.runtimeLogs,
    );
  });
}
