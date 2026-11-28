import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('missing hooks and bad json produce warnings not throws', () {
    final w1 = <String>[];
    expect(HookGroupedJsonParser.parse('{"version": 1}', w1), isEmpty);
    expect(w1, contains('hook_import_no_hooks'));
    final w2 = <String>[];
    expect(HookGroupedJsonParser.parse('not json', w2), isEmpty);
    expect(w2, contains('hook_import_invalid_json_shape'));
  });

  test('hooks envelope: non-map hooks key and empty hooks map warn', () {
    final w1 = <String>[];
    expect(HookGroupedJsonParser.parse('{"hooks": []}', w1), isEmpty);
    expect(w1, contains('hook_import_bad_hooks_envelope'));
    final w2 = <String>[];
    expect(HookGroupedJsonParser.parse('{"hooks": {}}', w2), isEmpty);
    expect(w2, contains('hook_import_no_hooks'));
  });
}
