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

/// The chip label and menu for one config option.
final class AcpConfigChipMenu {
  const AcpConfigChipMenu({required this.label, required this.specs});

  final String label;
  final List<TpActionMenuSpec> specs;
}

/// Builds one composer chip for a non-model config option.
///
/// Selects show `<option>: <current choice>` and one row per choice; booleans
/// show `<option>: <on/off>` with two rows. Returns null when the option has
/// nothing to choose (a select with fewer than two choices), so the caller can
/// skip it instead of rendering a dead chip.
AcpConfigChipMenu? buildAcpConfigChipMenu({
  required AcpConfigOption option,
  required String onLabel,
  required String offLabel,
}) {
  if (option.isBoolean) {
    final current = option.currentBoolean ?? false;
    return AcpConfigChipMenu(
      label: '${option.name}: ${current ? onLabel : offLabel}',
      specs: [
        TpActionMenuSpec.item(
          value: AcpConfigTogglePick(optionId: option.id, value: true),
          label: onLabel,
          selected: current,
        ),
        TpActionMenuSpec.item(
          value: AcpConfigTogglePick(optionId: option.id, value: false),
          label: offLabel,
          selected: !current,
        ),
      ],
    );
  }
  if (option.choices.length < 2) return null;
  return AcpConfigChipMenu(
    label: '${option.name}: ${_selectLabel(option)}',
    specs: [
      for (final choice in option.choices)
        TpActionMenuSpec.item(
          value: AcpConfigPick(optionId: option.id, value: choice.value),
          label: choice.name,
          trailingSubtitle: choice.description,
          selected: choice.value == option.currentValue,
        ),
    ],
  );
}

String _selectLabel(AcpConfigOption option) =>
    option.currentChoice?.name ?? option.currentValue ?? '—';
