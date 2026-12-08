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

/// ACP's reserved config-option categories.
///
/// The schema reserves exactly these four names (`acpd`
/// `SessionConfigOptionCategory`); every other value is defined by the agent,
/// so shared code never matches a custom string.
enum AcpConfigCategory { mode, model, modelConfig, thoughtLevel, other }

AcpConfigCategory acpConfigCategoryOf(String? raw) => switch (raw) {
  'mode' => AcpConfigCategory.mode,
  'model' => AcpConfigCategory.model,
  'model_config' => AcpConfigCategory.modelConfig,
  'thought_level' => AcpConfigCategory.thoughtLevel,
  _ => AcpConfigCategory.other,
};

extension AcpConfigCategoryWire on AcpConfigCategory {
  /// The ACP wire name, or '' for an agent-defined category.
  ///
  /// Used to match package preference defaults, which are keyed by ACP's
  /// reserved names rather than the client enum.
  String get wireName => switch (this) {
    AcpConfigCategory.mode => 'mode',
    AcpConfigCategory.model => 'model',
    AcpConfigCategory.modelConfig => 'model_config',
    AcpConfigCategory.thoughtLevel => 'thought_level',
    AcpConfigCategory.other => '',
  };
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
    this.category = AcpConfigCategory.other,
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

  /// ACP's semantic hint; custom agent categories arrive as
  /// [AcpConfigCategory.other].
  final AcpConfigCategory category;

  /// True when the option is the agent's reasoning-effort selector.
  bool get isThoughtLevel => category == AcpConfigCategory.thoughtLevel;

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
