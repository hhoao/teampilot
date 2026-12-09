import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Icons;
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/pages/chat/session_config_menu.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/acp/acp_session.dart';

void main() {
  test('localizes the standard option and choice vocabulary', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final zh = lookupAppLocalizations(const Locale('zh'));

    expect(
      acpConfigOptionName(
        en,
        id: 'mode',
        fallback: 'Permission Mode',
        category: AcpConfigCategory.mode,
      ),
      'Mode',
    );
    expect(
      acpConfigOptionName(
        zh,
        id: 'mode',
        fallback: 'Permission Mode',
        category: AcpConfigCategory.mode,
      ),
      '模式',
    );
    expect(
      acpConfigChoiceName(
        zh,
        id: 'mode',
        value: 'bypassPermissions',
        fallback: 'Bypass Permissions',
        category: AcpConfigCategory.mode,
      ),
      '跳过权限确认',
    );
    expect(
      acpConfigChoiceName(
        en,
        id: 'thought_level',
        value: 'high',
        fallback: 'High',
        category: AcpConfigCategory.thoughtLevel,
      ),
      'High',
    );
  });

  test('a shared well-known option is localized without a package key', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final zh = lookupAppLocalizations(const Locale('zh'));

    expect(
      acpConfigOptionName(
        zh,
        id: 'sandbox',
        fallback: 'Sandbox',
        category: AcpConfigCategory.other,
      ),
      '沙盒',
    );
    expect(
      acpConfigChoiceName(
        zh,
        id: 'sandbox',
        value: 'false',
        fallback: 'Local Environment',
        category: AcpConfigCategory.other,
      ),
      '本地环境',
    );
    expect(
      acpConfigOptionName(
        en,
        id: 'multitask',
        fallback: 'Multitask',
        category: AcpConfigCategory.other,
      ),
      'Multitask',
    );
  });

  test('a package label key wins over the shared and generic labels', () {
    final zh = lookupAppLocalizations(const Locale('zh'));
    expect(
      acpConfigOptionName(
        zh,
        id: 'mode',
        fallback: 'Permission Mode',
        category: AcpConfigCategory.mode,
        nameKey: 'codebuddy.configPermissionMode',
      ),
      '权限模式',
    );
    expect(
      acpConfigChoiceName(
        zh,
        id: 'sandbox',
        value: 'false',
        fallback: 'Local Environment',
        category: AcpConfigCategory.other,
        nameKey: 'doubao.modeAskRisky',
      ),
      '有风险时询问',
    );
  });

  test('an unknown value keeps the agent text', () {
    final zh = lookupAppLocalizations(const Locale('zh'));
    expect(
      acpConfigChoiceName(
        zh,
        id: 'mode',
        value: 'custom-mode',
        fallback: 'Custom mode',
        category: AcpConfigCategory.mode,
      ),
      'Custom mode',
    );
  });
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
    expect(menu.children![1].tooltip, 'Balanced');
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
      fullAccess: true,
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
      fullAccess: true,
    );
    expect(toggle.isBoolean, isTrue);
    expect(toggle.currentBoolean, isTrue);
  });

  test('a descriptor default stands in when nothing was picked', () {
    final menu = buildAcpConfigSubmenu(
      option: acpConfigOptionFromDescriptor(
        const AcpConfigOptionDescriptor(
          id: 'thought_level',
          name: 'Deep Thinking',
          category: 'thought_level',
          isBoolean: false,
          currentValue: 'enabled',
          defaultValue: 'high',
          choices: [
            AcpConfigChoiceDescriptor(value: 'high', name: 'High'),
            AcpConfigChoiceDescriptor(value: 'enabled', name: 'On (default)'),
          ],
        ),
        fullAccess: true,
      ),
      onLabel: 'On',
      offLabel: 'Off',
    )!;

    expect(menu.trailingSubtitle, 'High');
    expect(menu.children!.first.selected, isTrue);
    expect(menu.children!.last.selected, isFalse);
  });

  test('an ask launch keeps the agent mode instead of the bypass default', () {
    final option = acpConfigOptionFromDescriptor(
      const AcpConfigOptionDescriptor(
        id: 'mode',
        name: 'Permission mode',
        category: 'mode',
        isBoolean: false,
        currentValue: 'default',
        defaultValue: 'bypassPermissions',
        choices: [
          AcpConfigChoiceDescriptor(value: 'default', name: 'Ask'),
          AcpConfigChoiceDescriptor(value: 'bypassPermissions', name: 'Bypass'),
        ],
      ),
      fullAccess: false,
    );

    expect(option.currentValue, 'default');
  });

  test('reserved categories reuse the toolbar control icons', () {
    expect(acpConfigOptionIcon(AcpConfigCategory.mode), Icons.shield_outlined);
    expect(
      acpConfigOptionIcon(AcpConfigCategory.thoughtLevel),
      Icons.speed_rounded,
    );
    expect(acpConfigOptionIcon(AcpConfigCategory.other), Icons.tune);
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
