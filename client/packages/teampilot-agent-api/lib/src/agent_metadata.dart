import 'package:equatable/equatable.dart';

/// Agent-owned metadata. Replaces the app-side `Map<CliTool, ...>` tables
/// and the exhaustive l10n switch in the final state.
final class AgentMetadata extends Equatable {
  const AgentMetadata({
    required this.displayName,
    required this.icon,
    required this.hookSupport,
    required this.providerPersistenceStrategy,
    required this.usageCategory,
    required this.transport,
    this.iconKey,
    this.usageColor,
  });

  final String displayName;
  final String icon;
  final Map<String, Set<String>> hookSupport;
  final String providerPersistenceStrategy;
  final String usageCategory;
  final Set<String> transport;
  final String? iconKey;

  /// ARGB color (`0xAARRGGBB`) as an int so the api does not depend on
  /// material's `Color`.
  final int? usageColor;

  @override
  List<Object?> get props => [
    displayName,
    icon,
    hookSupport,
    providerPersistenceStrategy,
    usageCategory,
    transport,
    iconKey,
    usageColor,
  ];
}
