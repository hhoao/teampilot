import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';

import 'managed_provider.dart';

/// A package-owned template for a managed-provider ("balance & usage") entry.
///
/// Presets are contributed by agent packages through
/// [ManagedProviderUsageCapability]; the app aggregates them into one catalog
/// and never hard-codes an agent's preset table. The editor description is
/// derived from [template] by the app, so a preset carries no UI types.
@immutable
class ManagedProviderPreset extends Equatable {
  const ManagedProviderPreset({
    required this.id,
    required this.labelKey,
    required this.hintKey,
    required this.template,
    this.firstQuery = false,
    this.appProviderPresetIds = const [],
  });

  /// Stable id, unique across the aggregated catalog.
  final String id;

  /// i18n key resolved in the app's flat translation map (package i18n is
  /// merged into it).
  final String labelKey;
  final String hintKey;

  /// Template the editor seeds a new entry from.
  final ManagedProvider template;

  /// Run one query right after the entry is first saved.
  final bool firstQuery;

  /// App-provider preset ids this entry tracks: saving one of those official
  /// rows auto-creates this usage entry bound to the saved row.
  final List<String> appProviderPresetIds;

  @override
  List<Object?> get props => [
    id,
    labelKey,
    hintKey,
    template,
    firstQuery,
    appProviderPresetIds,
  ];
}
