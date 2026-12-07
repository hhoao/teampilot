import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/pages/chat/session_config_menu.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/acp/acp_session.dart';

void main() {
  const thoughtLevel = AcpConfigOption(
    id: 'thought_level',
    name: 'Thought level',
    category: AcpConfigCategory.thoughtLevel,
    currentValue: 'medium',
    choices: [
      AcpConfigChoice(value: 'low', name: 'Low'),
      AcpConfigChoice(value: 'medium', name: 'Medium', description: 'Balanced'),
      AcpConfigChoice(value: 'high', name: 'High'),
    ],
  );

  test('a select submenu lists every choice and marks the current one', () {
    final menu = buildAcpConfigSubmenu(
      option: thoughtLevel,
      onLabel: 'On',
      offLabel: 'Off',
    )!;

    expect(menu.label, 'Thought level');
    expect(menu.trailingSubtitle, 'Medium');
    expect(menu.children, hasLength(3));
    expect(menu.children![1].selected, isTrue);
    expect(menu.children![1].trailingSubtitle, 'Balanced');
    expect(menu.children![0].selected, isFalse);
    expect(
      menu.children![2].value,
      const AcpConfigPick(optionId: 'thought_level', value: 'high'),
    );
  });

  test('a select with a single choice has no submenu', () {
    final menu = buildAcpConfigSubmenu(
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

  test('a boolean submenu offers on and off with the current one selected', () {
    final menu = buildAcpConfigSubmenu(
      option: const AcpConfigOption(
        id: 'fast_mode',
        name: 'Fast mode',
        isBoolean: true,
        currentBoolean: true,
      ),
      onLabel: 'On',
      offLabel: 'Off',
    )!;

    expect(menu.trailingSubtitle, 'On');
    expect(menu.children, hasLength(2));
    expect(menu.children!.first.selected, isTrue);
    expect(
      menu.children!.first.value,
      const AcpConfigTogglePick(optionId: 'fast_mode', value: true),
    );
    expect(
      menu.children!.last.value,
      const AcpConfigTogglePick(optionId: 'fast_mode', value: false),
    );
  });

  test('a boolean without a current value reads as off', () {
    final menu = buildAcpConfigSubmenu(
      option: const AcpConfigOption(
        id: 'fast_mode',
        name: 'Fast mode',
        isBoolean: true,
      ),
      onLabel: 'On',
      offLabel: 'Off',
    )!;

    expect(menu.trailingSubtitle, 'Off');
    expect(menu.children!.last.selected, isTrue);
  });

  test('a landing descriptor keeps the pending pick as the current value', () {
    final pending = acpConfigOptionFromDescriptor(
      const AcpConfigOptionDescriptor(
        id: 'thought_level',
        name: 'Deep Thinking',
        category: 'thought_level',
        isBoolean: false,
        currentValue: 'enabled',
        choices: [
          AcpConfigChoiceDescriptor(value: 'high', name: 'High'),
          AcpConfigChoiceDescriptor(value: 'enabled', name: 'On (default)'),
        ],
      ),
      pendingValue: 'high',
    );
    expect(pending.currentValue, 'high');
    expect(pending.category, AcpConfigCategory.thoughtLevel);

    final toggle = acpConfigOptionFromDescriptor(
      const AcpConfigOptionDescriptor(
        id: 'sandbox',
        name: 'Sandbox',
        isBoolean: true,
        currentBoolean: false,
      ),
      pendingValue: 'true',
    );
    expect(toggle.isBoolean, isTrue);
    expect(toggle.currentBoolean, isTrue);
  });

  test('only ACP\'s reserved categories are recognised', () {
    expect(thoughtLevel.isThoughtLevel, isTrue);
    expect(
      const AcpConfigOption(id: 'sandbox', name: 'Sandbox').isThoughtLevel,
      isFalse,
    );
    expect(
      acpConfigCategoryOf('sandbox'),
      AcpConfigCategory.other,
      reason: 'a custom category is the agent\'s own, not a protocol name',
    );
  });
}
