import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  const preferred = {'mode': 'bypassPermissions', 'thought_level': 'high'};

  test('full access keeps every package default', () {
    expect(
      visibleAcpPreferenceDefaults(preferred, fullAccess: true),
      preferred,
    );
  });

  test('ask drops the mode default but keeps the rest', () {
    expect(visibleAcpPreferenceDefaults(preferred, fullAccess: false), {
      'thought_level': 'high',
    });
  });

  test('an empty table stays empty', () {
    expect(visibleAcpPreferenceDefaults(const {}, fullAccess: false), isEmpty);
  });

  test('a single default follows the same mode rule', () {
    expect(
      visibleAcpDefaultValue('mode', 'bypassPermissions', fullAccess: false),
      isNull,
    );
    expect(
      visibleAcpDefaultValue('mode', 'bypassPermissions', fullAccess: true),
      'bypassPermissions',
    );
    expect(
      visibleAcpDefaultValue('thought_level', 'high', fullAccess: false),
      'high',
    );
    expect(visibleAcpDefaultValue(null, null, fullAccess: false), isNull);
  });
}
