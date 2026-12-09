import 'package:flutter/widgets.dart' show IconData;
import 'package:material_ui/material_ui.dart' show Icons;
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n_extensions.dart';
import '../../services/acp/acp_session.dart';

/// Row icon for an ACP config option.
///
/// Reserved categories mirror the toolbar control that owns the same setting
/// (mode = the security chip, thought level = the effort row). Agent-specific
/// categories have no shared meaning, so the package supplies the icon and
/// this is only the fallback.
IconData acpConfigOptionIcon(AcpConfigCategory category) => switch (category) {
  AcpConfigCategory.mode => Icons.shield_outlined,
  AcpConfigCategory.model => Icons.memory,
  AcpConfigCategory.modelConfig => Icons.tune,
  AcpConfigCategory.thoughtLevel => Icons.speed_rounded,
  AcpConfigCategory.other => Icons.tune,
};

/// A menu pick that sets a select ACP config option.
///
/// Kept as a value object so [TpActionMenuSpec] routing cannot confuse a config
/// id and value with a model / mode / preset id (all are plain strings).
final class AcpConfigPick {
  const AcpConfigPick({required this.optionId, required this.value});

  final String optionId;
  final String value;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpConfigPick &&
          optionId == other.optionId &&
          value == other.value;

  @override
  int get hashCode => Object.hash(optionId, value);
}

/// A menu pick that flips a boolean ACP config option.
final class AcpConfigTogglePick {
  const AcpConfigTogglePick({required this.optionId, required this.value});

  final String optionId;
  final bool value;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpConfigTogglePick &&
          optionId == other.optionId &&
          value == other.value;

  @override
  int get hashCode => Object.hash(optionId, value);
}

/// Builds the landing row from the agent's cached descriptor.
///
/// A pending pick stands in for the current value, so the submenu marks the
/// choice the operator already made before the session existed. Without one
/// the package default wins over the agent's advertised current value: that is
/// what the launch will send, unless [fullAccess] is false and the default is
/// the bypass `mode` (see [visibleAcpDefaultValue]).
AcpConfigOption acpConfigOptionFromDescriptor(
  AcpConfigOptionDescriptor descriptor, {
  String? pendingValue,
  required bool fullAccess,
}) {
  final isBoolean = descriptor.isBoolean;
  final effective =
      pendingValue ??
      visibleAcpDefaultValue(
        descriptor.category,
        descriptor.defaultValue,
        fullAccess: fullAccess,
      );
  return AcpConfigOption(
    id: descriptor.id,
    name: descriptor.name,
    category: acpConfigCategoryOf(descriptor.category),
    isBoolean: isBoolean,
    currentValue: isBoolean ? null : (effective ?? descriptor.currentValue),
    currentBoolean: isBoolean
        ? (effective == null ? descriptor.currentBoolean : effective == 'true')
        : null,
    choices: [
      for (final choice in descriptor.choices)
        AcpConfigChoice(
          value: choice.value,
          name: choice.name,
          description: choice.description,
        ),
    ],
  );
}

/// Localized label for an ACP config option.
///
/// Resolution order: the package's [nameKey], the shared well-known option
/// vocabulary, ACP's reserved category, then the agent's own text. The package
/// key stays first so an agent can override the shared wording.
String acpConfigOptionName(
  AppLocalizations l10n, {
  required String id,
  required String fallback,
  required AcpConfigCategory category,
  String? nameKey,
}) {
  if (nameKey != null) return l10n.translationText(nameKey, fallback: fallback);
  final known = _wellKnownOptionKey(id);
  if (known != null) return l10n.translationText(known, fallback: fallback);
  return switch (category) {
    AcpConfigCategory.mode => l10n.acp.configMode,
    AcpConfigCategory.thoughtLevel => l10n.acp.configThinking,
    _ => fallback,
  };
}

/// Localized label for one choice of an ACP config option.
///
/// Resolution order: the package's per-value [nameKey], the shared vocabulary,
/// the standard mode / thought-level values, then the agent's text.
String acpConfigChoiceName(
  AppLocalizations l10n, {
  required String id,
  required String value,
  required String fallback,
  required AcpConfigCategory category,
  String? nameKey,
}) {
  final key =
      nameKey ?? _wellKnownChoiceKey(id, value) ?? _defaultChoiceKey(category, value);
  if (key == null) return fallback;
  return l10n.translationText(key, fallback: fallback);
}

/// Option ids whose meaning is agreed across agents even though ACP does not
/// reserve them. Matching these is safe: the value maps are keyed by the
/// option's own semantics, and a package can always override with [nameKey].
String? _wellKnownOptionKey(String id) => switch (id) {
  'sandbox' => 'acp.configSandbox',
  'multitask' => 'acp.configMultitask',
  _ => null,
};

String? _wellKnownChoiceKey(String id, String value) => switch (id) {
  'sandbox' => switch (value) {
    'true' => 'acp.configSandboxIsolated',
    'false' => 'acp.configSandboxLocal',
    _ => null,
  },
  _ => null,
};

String? _defaultChoiceKey(AcpConfigCategory category, String value) {
  if (category == AcpConfigCategory.mode) {
    return switch (value) {
      'default' || 'ask' => 'acp.modeAlwaysAsk',
      'acceptEdits' => 'acp.modeAcceptEdits',
      'plan' => 'acp.modePlan',
      'auto' => 'acp.modeAuto',
      'dontAsk' => 'acp.modeDontAsk',
      'bypassPermissions' || 'yolo' => 'acp.modeBypass',
      'fullAccess' => 'acp.modeFullAccess',
      'build' => 'acp.modeBuild',
      'agent' => 'acp.modeAgent',
      _ => null,
    };
  }
  if (category == AcpConfigCategory.thoughtLevel) {
    return switch (value) {
      'enabled' => 'acp.thinkingOn',
      'disabled' => 'acp.thinkingOff',
      'default' => 'acp.thinkingDefault',
      'none' => 'acp.thinkingNone',
      'minimal' => 'acp.thinkingMinimal',
      'low' => 'acp.thinkingLow',
      'medium' => 'acp.thinkingMedium',
      'high' => 'acp.thinkingHigh',
      'xhigh' => 'acp.thinkingXHigh',
      'max' => 'acp.thinkingMax',
      _ => null,
    };
  }
  return null;
}

/// Builds one "more options" submenu row for a non-model config option.
///
/// The row shows the option name with its current value as the trailing text,
/// and one child per choice. Returns null when the option has nothing to pick
/// (a select with fewer than two choices), so the caller can skip it instead of
/// rendering a dead row.
TpActionMenuSpec? buildAcpConfigSubmenu({
  required AcpConfigOption option,
  required String onLabel,
  required String offLabel,
  IconData? icon,
  String? label,
  String Function(AcpConfigChoice choice)? choiceLabel,
}) {
  final List<TpActionMenuSpec> children;
  final String current;
  if (option.isBoolean) {
    final on = option.currentBoolean ?? false;
    current = on ? onLabel : offLabel;
    children = [
      TpActionMenuSpec.item(
        value: AcpConfigTogglePick(optionId: option.id, value: true),
        label: onLabel,
        selected: on,
      ),
      TpActionMenuSpec.item(
        value: AcpConfigTogglePick(optionId: option.id, value: false),
        label: offLabel,
        selected: !on,
      ),
    ];
  } else {
    if (option.choices.length < 2) return null;
    current = _selectLabel(option, choiceLabel);
    children = [
      for (final choice in option.choices)
        TpActionMenuSpec.item(
          value: AcpConfigPick(optionId: option.id, value: choice.value),
          label: choiceLabel?.call(choice) ?? choice.name,
          // Descriptions run to a full sentence; inline they stretch the menu
          // to the window edge, so they live on hover instead.
          tooltip: choice.description,
          selected: choice.value == option.currentValue,
        ),
    ];
  }
  return TpActionMenuSpec.submenu(
    label: label ?? option.name,
    icon: icon,
    trailingSubtitle: current,
    children: children,
  );
}

String _selectLabel(
  AcpConfigOption option, [
  String Function(AcpConfigChoice choice)? choiceLabel,
]) {
  if (choiceLabel != null) {
    for (final choice in option.choices) {
      if (choice.value == option.currentValue) return choiceLabel(choice);
    }
  }
  return option.currentChoice?.name ?? option.currentValue ?? '—';
}
