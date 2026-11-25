import 'package:equatable/equatable.dart';

/// Presentation-only agent metadata.
///
/// Transport, hooks, persistence and trust are capability facts and must not
/// be duplicated here.
final class AgentMetadata extends Equatable {
  const AgentMetadata({
    required this.displayName,
    required this.icon,
    required this.usageCategory,
    this.iconKey,
    this.usageColor,
  });

  final String displayName;
  final String icon;
  final String usageCategory;
  final String? iconKey;

  /// ARGB color (`0xAARRGGBB`) as an int so the kernel stays free of Flutter.
  final int? usageColor;

  @override
  List<Object?> get props => [
    displayName,
    icon,
    usageCategory,
    iconKey,
    usageColor,
  ];
}
