import '../../models/managed_provider.dart';
import '../../models/managed_provider_usage_status_bar_preferences.dart';
import '../../models/provider_usage_snapshot.dart';

ManagedProviderUsageStatusBarPreferences resolveManagedProviderUsageStatusBar({
  required List<ManagedProvider> enabledProviders,
  required Map<String, ProviderUsageSnapshot> currentSnapshots,
  required Map<String, ProviderUsageSnapshot> previousSnapshots,
  required ManagedProviderUsageStatusBarPreferences currentPreferences,
}) {
  final preferences = currentPreferences.normalized();
  if (enabledProviders.isEmpty) {
    return preferences.copyWith(providerIds: const []);
  }

  final enabledIds = {for (final provider in enabledProviders) provider.id};
  final enabledOrder = {
    for (var i = 0; i < enabledProviders.length; i++) enabledProviders[i].id: i,
  };
  final currentIds = <String>[];
  final currentSeen = <String>{};
  for (final rawId in preferences.providerIds) {
    final id = rawId.trim();
    if (!enabledIds.contains(id) || !currentSeen.add(id)) continue;
    currentIds.add(id);
  }

  final decreases = <_ProviderDecrease>[];
  for (final provider in enabledProviders) {
    final previous = previousSnapshots[provider.id];
    final current = currentSnapshots[provider.id];
    final decrease = _decreaseBetween(previous, current);
    if (decrease == null) continue;
    decreases.add(
      _ProviderDecrease(
        providerId: provider.id,
        drop: decrease.drop,
        previous: decrease.previous,
        fetchedAt: current?.fetchedAt ?? -1,
      ),
    );
  }
  // Percent drops keep providers with different currencies and scales comparable.
  decreases.sort((a, b) {
    final left = b.drop * a.previous;
    final right = a.drop * b.previous;
    final byDrop = left.compareTo(right);
    if (byDrop != 0) return byDrop;
    final byFetchedAt = b.fetchedAt.compareTo(a.fetchedAt);
    if (byFetchedAt != 0) return byFetchedAt;
    return (enabledOrder[a.providerId] ?? 0).compareTo(
      enabledOrder[b.providerId] ?? 0,
    );
  });

  final displayCount = preferences.providerCount.clamp(
    1,
    enabledProviders.length,
  );
  final emitted = <String>{};
  final orderedIds = <String>[
    for (final decrease in decreases) decrease.providerId,
    ...currentIds,
    for (final provider in enabledProviders) provider.id,
  ];
  return preferences.copyWith(
    providerIds: orderedIds
        .where(emitted.add)
        .take(displayCount)
        .toList(growable: false),
  );
}

_Decrease? _decreaseBetween(
  ProviderUsageSnapshot? previous,
  ProviderUsageSnapshot? current,
) {
  if (previous == null || current == null) return null;
  final previousMeasure = previous.measures.firstOrNull;
  final currentMeasure = current.measures.firstOrNull;
  if (previousMeasure == null ||
      currentMeasure == null ||
      previousMeasure.label != currentMeasure.label ||
      previousMeasure.kind != currentMeasure.kind ||
      previousMeasure.unit != currentMeasure.unit ||
      previousMeasure.currency != currentMeasure.currency) {
    return null;
  }
  final previousValue = _primaryValue(previousMeasure);
  final currentValue = _primaryValue(currentMeasure);
  if (previousValue == null ||
      currentValue == null ||
      previousValue.field != currentValue.field ||
      previousValue.value.sign <= 0) {
    return null;
  }
  final drop = previousValue.value - currentValue.value;
  if (drop.sign <= 0) return null;
  return _Decrease(drop: drop, previous: previousValue.value);
}

_PrimaryValue? _primaryValue(ProviderUsageMeasure measure) {
  final values = <(_ProviderUsageMeasureField, String?)>[
    (_ProviderUsageMeasureField.remaining, measure.remaining),
    (_ProviderUsageMeasureField.used, measure.used),
    (_ProviderUsageMeasureField.total, measure.total),
  ];
  for (final (field, raw) in values) {
    if (raw == null) continue;
    final value = _Decimal.tryParse(raw);
    if (value == null) return null;
    return _PrimaryValue(field: field, value: value);
  }
  return null;
}

enum _ProviderUsageMeasureField { remaining, used, total }

class _PrimaryValue {
  const _PrimaryValue({required this.field, required this.value});

  final _ProviderUsageMeasureField field;
  final _Decimal value;
}

class _Decrease {
  const _Decrease({required this.drop, required this.previous});

  final _Decimal drop;
  final _Decimal previous;
}

class _ProviderDecrease {
  const _ProviderDecrease({
    required this.providerId,
    required this.drop,
    required this.previous,
    required this.fetchedAt,
  });

  final String providerId;
  final _Decimal drop;
  final _Decimal previous;
  final int fetchedAt;
}

class _Decimal {
  const _Decimal(this.unscaled, this.scale);

  static _Decimal? tryParse(String raw) {
    if (!RegExp(r'^-?\d+(?:\.\d+)?$').hasMatch(raw)) return null;
    final negative = raw.startsWith('-');
    final unsigned = negative ? raw.substring(1) : raw;
    final parts = unsigned.split('.');
    final fraction = parts.length == 2 ? parts[1] : '';
    final unscaled = BigInt.parse('${parts.first}$fraction');
    final value = _Decimal(unscaled, fraction.length);
    return negative ? -value : value;
  }

  final BigInt unscaled;
  final int scale;

  _Decimal operator -(_Decimal other) {
    final targetScale = scale > other.scale ? scale : other.scale;
    return _Decimal(
      _shifted(targetScale) - other._shifted(targetScale),
      targetScale,
    );
  }

  _Decimal operator *(_Decimal other) =>
      _Decimal(unscaled * other.unscaled, scale + other.scale);

  int compareTo(_Decimal other) => _shifted(
    scale > other.scale ? scale : other.scale,
  ).compareTo(other._shifted(scale > other.scale ? scale : other.scale));

  BigInt _shifted(int targetScale) =>
      unscaled * BigInt.from(10).pow(targetScale - scale);

  int get sign => unscaled.sign;

  _Decimal operator -() => _Decimal(-unscaled, scale);
}
