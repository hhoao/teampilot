import 'package:equatable/equatable.dart';

class ManagedProviderUsageStatusBarPreferences extends Equatable {
  const ManagedProviderUsageStatusBarPreferences({
    this.providerCount = 1,
    this.providerIds = const [],
  });

  factory ManagedProviderUsageStatusBarPreferences.fromJson(Object? json) {
    if (json is! Map) {
      return const ManagedProviderUsageStatusBarPreferences();
    }
    final rawCount = json['providerCount'];
    final rawIds = json['providerIds'];
    return ManagedProviderUsageStatusBarPreferences(
      providerCount: rawCount is int && rawCount > 0 ? rawCount : 1,
      providerIds: rawIds is List
          ? rawIds.whereType<String>().toList(growable: false)
          : const [],
    ).normalized();
  }

  final int providerCount;
  final List<String> providerIds;

  ManagedProviderUsageStatusBarPreferences normalized() {
    final count = providerCount > 0 ? providerCount : 1;
    final ids = <String>[];
    final seen = <String>{};
    for (final rawId in providerIds) {
      final id = rawId.trim();
      if (id.isEmpty || !seen.add(id)) continue;
      ids.add(id);
    }
    return ManagedProviderUsageStatusBarPreferences(
      providerCount: count,
      providerIds: List.unmodifiable(ids),
    );
  }

  ManagedProviderUsageStatusBarPreferences copyWith({
    int? providerCount,
    Iterable<String>? providerIds,
  }) => ManagedProviderUsageStatusBarPreferences(
    providerCount: providerCount ?? this.providerCount,
    providerIds: (providerIds ?? this.providerIds).toList(growable: false),
  ).normalized();

  Map<String, Object?> toJson() => {
    'providerCount': providerCount,
    'providerIds': providerIds,
  };

  @override
  List<Object?> get props => [providerCount, providerIds];
}
