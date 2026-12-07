import 'package:flutter/foundation.dart';

/// One choice inside a [CodebuddyConfigOptionSnapshot] select.
@immutable
class CodebuddyConfigChoiceSnapshot {
  const CodebuddyConfigChoiceSnapshot({
    required this.value,
    required this.name,
    this.description,
  });

  factory CodebuddyConfigChoiceSnapshot.fromJson(Map<String, Object?> json) {
    return CodebuddyConfigChoiceSnapshot(
      value: json['value']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      description: _text(json['description']),
    );
  }

  final String value;
  final String name;
  final String? description;

  Map<String, Object?> toJson() => {
    'value': value,
    'name': name,
    if (description != null) 'description': description,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CodebuddyConfigChoiceSnapshot &&
          value == other.value &&
          name == other.name &&
          description == other.description;

  @override
  int get hashCode => Object.hash(value, name, description);
}

/// A session config option the account reports in its `session/new` answer.
///
/// The ACP probe that already fetches the model catalog for the pickers reads
/// the same response, so these ride along with the cached models: the landing
/// surface can show what the agent will offer before a real session exists.
@immutable
class CodebuddyConfigOptionSnapshot {
  const CodebuddyConfigOptionSnapshot({
    required this.id,
    required this.name,
    required this.type,
    this.description,
    this.category,
    this.currentValue,
    this.currentBoolean,
    this.choices = const [],
  });

  factory CodebuddyConfigOptionSnapshot.fromJson(Map<String, Object?> json) {
    final rawChoices = json['choices'];
    return CodebuddyConfigOptionSnapshot(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      type: json['type']?.toString() ?? '',
      description: _text(json['description']),
      category: _text(json['category']),
      currentValue: _text(json['currentValue']),
      currentBoolean: json['currentBoolean'] is bool
          ? json['currentBoolean'] as bool
          : null,
      choices: rawChoices is List
          ? [
              for (final entry in rawChoices)
                if (entry is Map)
                  CodebuddyConfigChoiceSnapshot.fromJson(
                    Map<String, Object?>.from(entry),
                  ),
            ]
          : const [],
    );
  }

  /// `session/set_config_option` id.
  final String id;

  /// Label the agent reports ("Deep Thinking", "Context", …).
  final String name;

  /// `select` or `boolean`; other shapes have nothing to render.
  final String type;
  final String? description;

  /// ACP's semantic hint (`mode`, `model`, `thought_level`, or a custom name).
  final String? category;

  /// Selected choice value (select only).
  final String? currentValue;

  /// Switch position (boolean only).
  final bool? currentBoolean;

  /// Selectable choices, in the agent's order (select only).
  final List<CodebuddyConfigChoiceSnapshot> choices;

  bool get isBoolean => type == 'boolean';

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'type': type,
    if (description != null) 'description': description,
    if (category != null) 'category': category,
    if (currentValue != null) 'currentValue': currentValue,
    if (currentBoolean != null) 'currentBoolean': currentBoolean,
    if (choices.isNotEmpty) 'choices': [for (final c in choices) c.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CodebuddyConfigOptionSnapshot &&
          id == other.id &&
          name == other.name &&
          type == other.type &&
          description == other.description &&
          category == other.category &&
          currentValue == other.currentValue &&
          currentBoolean == other.currentBoolean &&
          listEquals(choices, other.choices);

  @override
  int get hashCode => Object.hash(
    id,
    name,
    type,
    description,
    category,
    currentValue,
    currentBoolean,
    Object.hashAll(choices),
  );
}

/// Reads the `configOptions` array of a `session/new` answer.
///
/// Only `select` and `boolean` shapes can be rendered; anything else is kept
/// out rather than handed to the UI as a dead control.
List<CodebuddyConfigOptionSnapshot> parseCodebuddyConfigOptions(Object? raw) {
  if (raw is! List) return const [];
  final out = <CodebuddyConfigOptionSnapshot>[];
  for (final entry in raw) {
    if (entry is! Map) continue;
    final json = Map<String, Object?>.from(entry);
    final id = json['id']?.toString().trim() ?? '';
    if (id.isEmpty) continue;
    final type = json['type']?.toString().trim() ?? '';
    final isBoolean = type == 'boolean';
    final rawChoices = json['options'];
    final choices = rawChoices is List
        ? <CodebuddyConfigChoiceSnapshot>[
            for (final choice in rawChoices)
              if (choice is Map)
                CodebuddyConfigChoiceSnapshot(
                  value: choice['value']?.toString() ?? '',
                  name: choice['name']?.toString() ?? '',
                  description: _text(choice['description']),
                ),
          ]
        : const <CodebuddyConfigChoiceSnapshot>[];
    if (!isBoolean && !(type == 'select' && choices.length >= 2)) continue;
    final current = json['currentValue'];
    out.add(
      CodebuddyConfigOptionSnapshot(
        id: id,
        name: json['name']?.toString() ?? '',
        type: type,
        description: _text(json['description']),
        category: _text(json['category']),
        currentValue: isBoolean ? null : _text(current),
        currentBoolean: isBoolean && current is bool ? current : null,
        choices: choices,
      ),
    );
  }
  return out;
}

String? _text(Object? value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? null : text;
}
