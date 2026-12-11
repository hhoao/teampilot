import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/storage_maintenance/storage_path_rules.dart';
import 'package:teampilot/services/storage_maintenance/storage_usage_models.dart';

const _toolIds = {
  'codex',
  'opencode',
  'cursor',
  'qoder-cn',
  'claude',
  'codebuddy',
};

void main() {
  const rules = StoragePathRules(toolIds: _toolIds);

  test('matches log and cache directories at tool depth', () {
    expect(
      rules.classify('runtime/codex/logs/a.log'),
      StorageCategory.runtimeLogs,
    );
    expect(
      rules.classify('runtime/codex/traces/1.json'),
      StorageCategory.runtimeLogs,
    );
    expect(
      rules.classify('runtime/codex/file-history/2'),
      StorageCategory.runtimeLogs,
    );
    expect(
      rules.classify('runtime/opencode/cache/x'),
      StorageCategory.cliCaches,
    );
    expect(
      rules.classify('runtime/opencode/node_modules/a/b.js'),
      StorageCategory.cliCaches,
    );
    expect(
      rules.classify('runtime/codex/.tmp/plugins/x'),
      StorageCategory.cliCaches,
    );
  });

  test('matches the member and shared runtime shapes', () {
    expect(
      rules.classify('runtime/developer/codex/logs/a.log'),
      StorageCategory.runtimeLogs,
    );
    expect(
      rules.classify('runtime/_shared/cursor/cache/x'),
      StorageCategory.cliCaches,
    );
  });

  test('matches plugin cache but not sqlite sidecar files', () {
    expect(
      rules.classify('runtime/codex/plugins/cache/mp/a.pptx'),
      StorageCategory.cliCaches,
    );
    expect(rules.classify('runtime/codex/state_5.sqlite-wal'), isNull);
    expect(rules.classify('runtime/codex/state_5.sqlite-shm'), isNull);
  });

  test('never matches a tool subdirectory whose name collides', () {
    expect(rules.classify('runtime/codex/skills/logs/a.log'), isNull);
    expect(rules.classify('runtime/codex/projects/cache/x'), isNull);
    expect(rules.classify('runtime/codex/sessions/tmp/x'), isNull);
  });

  test('never matches below three runtime segments', () {
    expect(rules.classify('runtime/codex/skills/s/logs/a.txt'), isNull);
    expect(
      rules.classify('runtime/codex/plugins/marketplaces/x/cache/a'),
      isNull,
    );
    expect(rules.classify('bus/mail/a.jsonl'), isNull);
    expect(rules.classify('rewind/personal/objects/00/ab'), isNull);
    expect(rules.classify('session.json'), isNull);
  });

  test('handles windows separators', () {
    expect(
      rules.classify(r'runtime\codex\logs\a.log'),
      StorageCategory.runtimeLogs,
    );
  });
}
