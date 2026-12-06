part of 'acp_session.dart';

/// One choice inside an [AcpConfigOption] select.
class AcpConfigChoice {
  const AcpConfigChoice({
    required this.value,
    required this.name,
    this.description,
  });

  /// Wire value passed to `session/set_config_option`.
  final String value;
  final String name;
  final String? description;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpConfigChoice &&
          value == other.value &&
          name == other.name &&
          description == other.description;

  @override
  int get hashCode => Object.hash(value, name, description);
}

/// One agent-advertised config option other than the model selector.
///
/// Thought level, speed, and boolean toggles arrive as these. The model
/// selector keeps its own [AcpModelState] because it carries credits and the
/// launch-identity mapping.
class AcpConfigOption {
  const AcpConfigOption({
    required this.id,
    required this.name,
    this.description,
    this.category,
    this.isBoolean = false,
    this.currentValue,
    this.currentBoolean,
    this.choices = const [],
  });

  /// Config option id used by `session/set_config_option`.
  final String id;

  /// Human-readable label the agent reports.
  final String name;
  final String? description;

  /// Semantic hint (`thought_level`, `model_config`, …), when reported.
  final String? category;

  /// True for an on/off switch; false for a select.
  final bool isBoolean;

  /// Currently selected choice value (select only).
  final String? currentValue;

  /// Current switch position (boolean only).
  final bool? currentBoolean;

  /// Selectable choices, in the agent's order (select only).
  final List<AcpConfigChoice> choices;

  AcpConfigChoice? get currentChoice {
    for (final choice in choices) {
      if (choice.value == currentValue) return choice;
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpConfigOption &&
          id == other.id &&
          name == other.name &&
          description == other.description &&
          category == other.category &&
          isBoolean == other.isBoolean &&
          currentValue == other.currentValue &&
          currentBoolean == other.currentBoolean &&
          _sameChoices(choices, other.choices);

  @override
  int get hashCode => Object.hash(
    id,
    name,
    description,
    category,
    isBoolean,
    currentValue,
    currentBoolean,
    Object.hashAll(choices),
  );

  static bool _sameChoices(List<AcpConfigChoice> a, List<AcpConfigChoice> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// The agent replaced its non-model config options.
final class AcpConfigOptionsUpdate extends AcpSessionUpdate {
  const AcpConfigOptionsUpdate(this.options);

  final List<AcpConfigOption> options;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpConfigOptionsUpdate && _sameOptions(options, other.options);

  @override
  int get hashCode => Object.hashAll(options);

  static bool _sameOptions(List<AcpConfigOption> a, List<AcpConfigOption> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
