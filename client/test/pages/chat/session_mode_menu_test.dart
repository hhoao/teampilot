import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/pages/chat/session_mode_menu.dart';
import 'package:teampilot/services/acp/acp_session.dart';

void main() {
  test('one row per mode, current one selected', () {
    const state = AcpModeState(
      currentId: 'plan',
      options: [
        AcpModeOption(id: 'default', name: 'Default'),
        AcpModeOption(id: 'plan', name: 'Plan', description: 'Read-only'),
      ],
    );

    final specs = buildSessionModeMenuSpecs(modeState: state);

    expect(specs, hasLength(2));
    expect(specs[0].value, const AcpModePick('default'));
    expect(specs[0].label, 'Default');
    expect(specs[0].selected, isFalse);
    expect(specs[1].value, const AcpModePick('plan'));
    expect(specs[1].selected, isTrue);
    expect(specs[1].trailingSubtitle, 'Read-only');
  });
}
