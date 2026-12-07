import 'package:flutter/widgets.dart' show IconData;
import 'package:shared_ui/shared_ui.dart';

import '../../services/acp/acp_session.dart';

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
    current = _selectLabel(option);
    children = [
      for (final choice in option.choices)
        TpActionMenuSpec.item(
          value: AcpConfigPick(optionId: option.id, value: choice.value),
          label: choice.name,
          trailingSubtitle: choice.description,
          selected: choice.value == option.currentValue,
        ),
    ];
  }
  return TpActionMenuSpec.submenu(
    label: option.name,
    icon: icon,
    trailingSubtitle: current,
    children: children,
  );
}

/// Config-option categories the composer menu also owns natively.
///
/// Reasoning effort and the context window are launch identity fields, so an
/// agent that advertises a live option for the same thing would otherwise show
/// two rows for one setting: the agent's value wins.
const acpThoughtLevelCategory = 'thought_level';
const acpContextCategory = 'context';

/// True when the agent advertises a live option in [category].
bool acpDeclaresConfigCategory(
  List<AcpConfigOption> options,
  String category,
) => options.any((option) => option.category == category);

String _selectLabel(AcpConfigOption option) =>
    option.currentChoice?.name ?? option.currentValue ?? '—';
