import 'package:flutter/foundation.dart';
import 'package:teampilot_common/agent_id.dart';

import 'package:teampilot_common/teampilot_common.dart';

@immutable
class CliPreset {
  const CliPreset({
    required this.id,
    required this.name,
    required this.cli,
    required this.provider,
    required this.model,
    this.effort = '',
    required this.createdAt,
    required this.updatedAt,
    this.lastUsedAt = 0,
  });

  factory CliPreset.fromJson(Map<String, Object?> json) {
    return CliPreset(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      cli: decodeAgentId(json['cli'], fallback: kDefaultAgentId.value),
      provider: json['provider'] as String? ?? '',
      model: json['model'] as String? ?? '',
      effort: json['effort'] as String? ?? '',
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      lastUsedAt: (json['lastUsedAt'] as num?)?.toInt() ?? 0,
    );
  }

  final String id;
  final String name;
  final AgentId cli;
  final String provider;
  final String model;
  final String effort;
  final int createdAt;
  final int updatedAt;

  /// Epoch ms of the last time this preset was selected in a compose cascade
  /// menu. `0` means never selected (or loaded from a pre-field file).
  final int lastUsedAt;

  CliPreset copyWith({
    String? id,
    String? name,
    AgentId? cli,
    String? provider,
    String? model,
    String? effort,
    int? createdAt,
    int? updatedAt,
    int? lastUsedAt,
  }) {
    return CliPreset(
      id: id ?? this.id,
      name: name ?? this.name,
      cli: cli ?? this.cli,
      provider: provider ?? this.provider,
      model: model ?? this.model,
      effort: effort ?? this.effort,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      lastUsedAt: lastUsedAt ?? this.lastUsedAt,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'name': name,
      'cli': cli.value,
      'provider': provider,
      'model': model,
      if (effort.isNotEmpty) 'effort': effort,
      'createdAt': createdAt,
      'updatedAt': updatedAt,
      if (lastUsedAt != 0) 'lastUsedAt': lastUsedAt,
    };
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is CliPreset &&
            runtimeType == other.runtimeType &&
            id == other.id &&
            name == other.name &&
            cli == other.cli &&
            provider == other.provider &&
            model == other.model &&
            effort == other.effort &&
            createdAt == other.createdAt &&
            updatedAt == other.updatedAt &&
            lastUsedAt == other.lastUsedAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    cli,
    provider,
    model,
    effort,
    createdAt,
    updatedAt,
    lastUsedAt,
  );
}
