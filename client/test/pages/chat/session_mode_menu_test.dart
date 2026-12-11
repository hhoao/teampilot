import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/pages/chat/session_mode_menu.dart';
import 'package:teampilot/services/acp/acp_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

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
    expect(specs[1].tooltip, 'Read-only');
  });

  test('declared modes override the agent text in labels and tooltips', () {
    const state = AcpModeState(
      currentId: 'yolo',
      options: [
        AcpModeOption(
          id: 'yolo',
          name: 'Bypass Permissions',
          description: 'Accepts all permissions',
        ),
      ],
    );
    const declared = [
      AcpModeDescriptor(
        id: 'yolo',
        nameKey: 'qoder.modeBypass',
        descriptionKey: 'qoder.modeBypassHint',
        requiresFullAccess: true,
      ),
    ];
    final l10n = AppLocalizationsEn();

    final specs = buildSessionModeMenuSpecs(
      modeState: state,
      label: (option) => acpModeName(l10n, option: option, declared: declared),
      description: (option) =>
          acpModeDescription(l10n, option: option, declared: declared),
    );

    expect(specs.single.label, 'Bypass permissions');
    expect(specs.single.tooltip, 'Accepts all permissions');
  });

  test('undeclared ids keep the agent text', () {
    const state = AcpModeState(
      currentId: 'new',
      options: [
        AcpModeOption(
          id: 'new',
          name: 'New Mode',
          description: 'Fresh from the agent',
        ),
      ],
    );
    final l10n = AppLocalizationsEn();

    expect(acpModeName(l10n, option: state.options.single), 'New Mode');
    expect(
      acpModeDescription(l10n, option: state.options.single),
      'Fresh from the agent',
    );
  });
}
