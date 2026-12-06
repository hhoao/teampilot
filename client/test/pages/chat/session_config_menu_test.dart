import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/pages/chat/session_config_menu.dart';
import 'package:teampilot/services/acp/acp_session.dart';

void main() {
  const thoughtLevel = AcpConfigOption(
    id: 'thought_level',
    name: 'Thought level',
    currentValue: 'medium',
    choices: [
      AcpConfigChoice(value: 'low', name: 'Low'),
      AcpConfigChoice(value: 'medium', name: 'Medium', description: 'Balanced'),
      AcpConfigChoice(value: 'high', name: 'High'),
    ],
  );

  test('a select chip lists every choice and marks the current one', () {
    final menu = buildAcpConfigChipMenu(
      option: thoughtLevel,
      onLabel: 'On',
      offLabel: 'Off',
    )!;

    expect(menu.label, 'Thought level: Medium');
    expect(menu.specs, hasLength(3));
    expect(menu.specs[1].selected, isTrue);
    expect(menu.specs[1].trailingSubtitle, 'Balanced');
    expect(menu.specs[0].selected, isFalse);
    expect(
      menu.specs[2].value,
      const AcpConfigPick(optionId: 'thought_level', value: 'high'),
    );
  });

  test('a select with a single choice has no menu', () {
    final menu = buildAcpConfigChipMenu(
      option: const AcpConfigOption(
        id: 'verbosity',
        name: 'Verbosity',
        currentValue: 'normal',
        choices: [AcpConfigChoice(value: 'normal', name: 'Normal')],
      ),
      onLabel: 'On',
      offLabel: 'Off',
    );

    expect(menu, isNull);
  });

  test('a boolean chip offers on and off with the current one selected', () {
    final menu = buildAcpConfigChipMenu(
      option: const AcpConfigOption(
        id: 'fast_mode',
        name: 'Fast mode',
        isBoolean: true,
        currentBoolean: true,
      ),
      onLabel: 'On',
      offLabel: 'Off',
    )!;

    expect(menu.label, 'Fast mode: On');
    expect(menu.specs, hasLength(2));
    expect(menu.specs.first.selected, isTrue);
    expect(
      menu.specs.first.value,
      const AcpConfigTogglePick(optionId: 'fast_mode', value: true),
    );
    expect(
      menu.specs.last.value,
      const AcpConfigTogglePick(optionId: 'fast_mode', value: false),
    );
  });

  test('a boolean without a current value reads as off', () {
    final menu = buildAcpConfigChipMenu(
      option: const AcpConfigOption(
        id: 'fast_mode',
        name: 'Fast mode',
        isBoolean: true,
      ),
      onLabel: 'On',
      offLabel: 'Off',
    )!;

    expect(menu.label, 'Fast mode: Off');
    expect(menu.specs.last.selected, isTrue);
  });
}
