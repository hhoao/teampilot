import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'credential_contracts.dart';

/// Immutable provider metadata plus typed configuration. Config fields retain
/// their declared form order; credential values are represented only by an
/// opaque [CredentialReference].
final class ProviderDescriptor extends Equatable {
  const ProviderDescriptor({
    required this.agentId,
    required this.id,
    required this.name,
    required this.config,
    this.credential,
    this.defaultModelId,
  }) : assert(id.length > 0),
       assert(name.length > 0);

  final AgentId agentId;
  final String id;
  final String name;
  final ProviderConfigFields config;
  final CredentialReference? credential;
  final String? defaultModelId;

  @override
  List<Object?> get props => [
    agentId,
    id,
    name,
    config,
    credential,
    defaultModelId,
  ];
}

/// One named typed value in a provider configuration form.
final class ProviderConfigEntry extends Equatable {
  const ProviderConfigEntry({required this.key, required this.value})
    : assert(key != '');

  final String key;
  final ProviderConfigValue value;

  @override
  List<Object?> get props => [key, value];
}

sealed class ProviderConfigValue extends Equatable {
  const ProviderConfigValue();
}

final class ProviderConfigNull extends ProviderConfigValue {
  const ProviderConfigNull();

  @override
  List<Object?> get props => const [];
}

final class ProviderConfigBoolean extends ProviderConfigValue {
  const ProviderConfigBoolean(this.value);

  final bool value;

  @override
  List<Object?> get props => [value];
}

final class ProviderConfigInteger extends ProviderConfigValue {
  const ProviderConfigInteger(this.value);

  final int value;

  @override
  List<Object?> get props => [value];
}

final class ProviderConfigNumber extends ProviderConfigValue {
  factory ProviderConfigNumber(double value) {
    if (!value.isFinite) {
      throw ArgumentError.value(value, 'value', 'must be finite');
    }
    return ProviderConfigNumber._(value);
  }

  const ProviderConfigNumber._(this.value);

  final double value;

  @override
  List<Object?> get props => [value];
}

final class ProviderConfigText extends ProviderConfigValue {
  const ProviderConfigText(this.value);

  final String value;

  @override
  List<Object?> get props => [value];
}

final class ProviderConfigList extends ProviderConfigValue {
  ProviderConfigList(Iterable<ProviderConfigValue> values)
    : values = List.unmodifiable(values);

  final List<ProviderConfigValue> values;

  @override
  List<Object?> get props => [values];
}

/// Ordered configuration fields. Raw maps never escape the codec boundary.
final class ProviderConfigFields extends ProviderConfigValue {
  ProviderConfigFields(Iterable<ProviderConfigEntry> entries)
    : entries = List.unmodifiable(entries) {
    final keys = <String>{};
    for (final entry in this.entries) {
      if (!keys.add(entry.key)) {
        throw ArgumentError('Duplicate provider config key: ${entry.key}');
      }
    }
  }

  final List<ProviderConfigEntry> entries;

  @override
  List<Object?> get props => [entries];
}

/// Agent-owned mapping between native persistence documents and typed provider
/// values. Maps are confined to this interface and its JSON codec boundary.
abstract interface class ProviderConfigCodec implements AgentCapability {
  ProviderDescriptor decodeProvider(Map<String, Object?> json);

  Map<String, Object?> encodeProvider(ProviderDescriptor provider);

  ProviderConfigFields decodeConfig(Map<String, Object?> json);

  Map<String, Object?> encodeConfig(ProviderConfigFields config);

  /// Decodes one explicitly tagged JSON value. Untagged primitives are
  /// rejected so integer and number values cannot be confused.
  static ProviderConfigValue decodeValue(Object? json) {
    final value = _jsonObject(json, 'ProviderConfigValue');
    final type = _requiredString(value, 'type');
    switch (type) {
      case 'null':
        _expectKeys(value, const {'type'});
        return const ProviderConfigNull();
      case 'boolean':
        _expectKeys(value, const {'type', 'value'});
        final raw = value['value'];
        if (raw is! bool) {
          throw const FormatException('boolean value must be a bool');
        }
        return ProviderConfigBoolean(raw);
      case 'integer':
        _expectKeys(value, const {'type', 'value'});
        final raw = value['value'];
        if (raw is! int) {
          throw const FormatException('integer value must be an int');
        }
        return ProviderConfigInteger(raw);
      case 'number':
        _expectKeys(value, const {'type', 'value'});
        final raw = value['value'];
        if (raw is! double || !raw.isFinite) {
          throw const FormatException('number value must be a finite double');
        }
        return ProviderConfigNumber(raw);
      case 'text':
        _expectKeys(value, const {'type', 'value'});
        final raw = value['value'];
        if (raw is! String) {
          throw const FormatException('text value must be a String');
        }
        return ProviderConfigText(raw);
      case 'list':
        _expectKeys(value, const {'type', 'items'});
        return ProviderConfigList(_decodeList(value['items']));
      case 'fields':
        _expectKeys(value, const {'type', 'entries'});
        return ProviderConfigFields(_decodeEntries(value['entries']));
      default:
        throw const FormatException('Unknown provider config value type');
    }
  }

  /// Encodes one typed value as tagged JSON data. Field and list order is the
  /// declared order, making repeated encoding deterministic without a map.
  static Object? encodeValue(ProviderConfigValue value) => switch (value) {
    ProviderConfigNull() => const {'type': 'null'},
    ProviderConfigBoolean(:final value) => {'type': 'boolean', 'value': value},
    ProviderConfigInteger(:final value) => {'type': 'integer', 'value': value},
    ProviderConfigNumber(:final value) => {'type': 'number', 'value': value},
    ProviderConfigText(:final value) => {'type': 'text', 'value': value},
    ProviderConfigList(:final values) => {
      'type': 'list',
      'items': [for (final item in values) encodeValue(item)],
    },
    ProviderConfigFields(:final entries) => {
      'type': 'fields',
      'entries': [
        for (final entry in entries)
          {'key': entry.key, 'value': encodeValue(entry.value)},
      ],
    },
  };
}

Map<String, Object?> _jsonObject(Object? json, String description) {
  if (json is! Map<String, Object?>) {
    throw FormatException('$description must be a JSON object');
  }
  return json;
}

String _requiredString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! String || value.isEmpty) {
    throw FormatException('$key must be a non-empty String');
  }
  return value;
}

void _expectKeys(Map<String, Object?> json, Set<String> expected) {
  if (json.length != expected.length || !json.keys.every(expected.contains)) {
    throw const FormatException(
      'Provider config JSON has missing or unknown keys',
    );
  }
}

Iterable<ProviderConfigValue> _decodeList(Object? raw) sync* {
  if (raw is! List) {
    throw const FormatException('list items must be a JSON array');
  }
  for (final item in raw) {
    yield ProviderConfigCodec.decodeValue(item);
  }
}

Iterable<ProviderConfigEntry> _decodeEntries(Object? raw) sync* {
  if (raw is! List) {
    throw const FormatException('field entries must be a JSON array');
  }
  final keys = <String>{};
  for (final item in raw) {
    final entry = _jsonObject(item, 'ProviderConfigEntry');
    _expectKeys(entry, const {'key', 'value'});
    final key = _requiredString(entry, 'key');
    if (!keys.add(key)) {
      throw const FormatException('Duplicate provider config field key');
    }
    yield ProviderConfigEntry(
      key: key,
      value: ProviderConfigCodec.decodeValue(entry['value']),
    );
  }
}
