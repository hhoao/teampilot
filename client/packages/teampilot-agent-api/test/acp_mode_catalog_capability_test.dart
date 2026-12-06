import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  const manual = AcpModeDescriptor(id: 'default', nameKey: 'demo.modeManual');
  const bypass = AcpModeDescriptor(
    id: 'bypassPermissions',
    nameKey: 'demo.modeBypass',
    requiresFullAccess: true,
  );

  test('descriptors are value objects', () {
    expect(
      const AcpModeDescriptor(id: 'plan', nameKey: 'demo.modePlan'),
      const AcpModeDescriptor(id: 'plan', nameKey: 'demo.modePlan'),
    );
    expect(
      const AcpModeDescriptor(id: 'plan', nameKey: 'demo.modePlan'),
      isNot(const AcpModeDescriptor(id: 'plan', nameKey: 'demo.modeAsk')),
    );
  });

  test('full access keeps every declared mode', () {
    expect(visibleDeclaredModes(const [manual, bypass], fullAccess: true), [
      manual,
      bypass,
    ]);
  });

  test('ask hides the modes the agent only offers behind its bypass flag', () {
    expect(visibleDeclaredModes(const [manual, bypass], fullAccess: false), [
      manual,
    ]);
  });
}
