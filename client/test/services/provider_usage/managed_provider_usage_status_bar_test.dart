import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/managed_provider_usage_status_bar_preferences.dart';
import 'package:teampilot/services/provider_usage/managed_provider_usage_status_bar.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

ManagedProvider _p(String id) => ManagedProvider(
  id: id,
  name: id,
  kind: ManagedProviderKind.apiBalance,
  queryId: 'fake',
  credentialSource: const ManagedProviderOwnSecret(secretRef: ''),
  endpointConfig: ManagedProviderEndpointConfig(
    url: 'https://example.test/usage',
  ),
);

ProviderUsageSnapshot _snap(
  String id, {
  String? remaining = '10',
  String? used,
  String? total,
  int fetchedAt = 100,
  ProviderUsageStatus status = ProviderUsageStatus.ready,
}) => ProviderUsageSnapshot(
  providerId: id,
  status: status,
  fetchedAt: fetchedAt,
  measures: [
    ProviderUsageMeasure(
      label: 'Balance',
      kind: ProviderUsageMeasureKind.balance,
      remaining: remaining,
      used: used,
      total: total,
      unit: 'USD',
    ),
  ],
);

ManagedProviderUsageStatusBarPreferences _resolve({
  List<ManagedProvider>? providers,
  Map<String, ProviderUsageSnapshot> current = const {},
  Map<String, ProviderUsageSnapshot> previous = const {},
  int count = 1,
  List<String> ids = const [],
}) => resolveManagedProviderUsageStatusBar(
  enabledProviders: providers ?? [_p('a'), _p('b'), _p('c')],
  currentSnapshots: current,
  previousSnapshots: previous,
  currentPreferences: ManagedProviderUsageStatusBarPreferences(
    providerCount: count,
    providerIds: ids,
  ),
);

void main() {
  test('empty enabled list clears IDs and keeps a valid count', () {
    final result = _resolve(providers: [], count: 0, ids: const ['a']);

    expect(result.providerIds, isEmpty);
    expect(result.providerCount, 1);
  });

  test('cold start fills from the first enabled providers', () {
    expect(_resolve(count: 2).providerIds, ['a', 'b']);
  });

  test('cold start ignores cached fetchedAt order', () {
    final result = _resolve(
      current: {
        'a': _snap('a', fetchedAt: 100),
        'b': _snap('b', fetchedAt: 200),
      },
    );

    expect(result.providerIds, ['a']);
  });

  test('ranks decreasing providers by percentage drop', () {
    final result = _resolve(
      current: {
        'a': _snap('a', remaining: '90'),
        'b': _snap('b', remaining: '10'),
        'c': _snap('c', remaining: '1000'),
      },
      previous: {
        'a': _snap('a', remaining: '100'),
        'b': _snap('b', remaining: '20'),
        'c': _snap('c', remaining: '1000'),
      },
      ids: const ['c'],
    );

    expect(result.providerIds, ['b']);
  });

  test('unchanged providers do not join the decrease comparison', () {
    final result = _resolve(
      current: {
        'a': _snap('a', remaining: '90'),
        'b': _snap('b', remaining: '20', fetchedAt: 200),
      },
      previous: {
        'a': _snap('a', remaining: '100'),
        'b': _snap('b', remaining: '20'),
      },
      ids: const ['b'],
    );

    expect(result.providerIds, ['a']);
  });

  test('no decrease preserves IDs and fills newly available slots', () {
    final result = _resolve(
      current: {
        'a': _snap('a', remaining: '11'),
        'b': _snap('b', remaining: '20', fetchedAt: 200),
      },
      previous: {
        'a': _snap('a', remaining: '10'),
        'b': _snap('b', remaining: '20'),
      },
      count: 2,
      ids: const ['b'],
    );

    expect(result.providerIds, ['b', 'a']);
  });

  test('multiple decreases are ordered and truncated to display count', () {
    final result = _resolve(
      current: {
        'a': _snap('a', remaining: '50'),
        'b': _snap('b', remaining: '9'),
        'c': _snap('c', remaining: '10'),
      },
      previous: {
        'a': _snap('a', remaining: '100'),
        'b': _snap('b', remaining: '10'),
        'c': _snap('c', remaining: '100'),
      },
      count: 2,
    );

    expect(result.providerIds, ['c', 'a']);
  });

  test('equal percentage drops prefer the most recently fetched', () {
    final result = _resolve(
      current: {
        'a': _snap('a', remaining: '9', fetchedAt: 100),
        'b': _snap('b', remaining: '18', fetchedAt: 200),
      },
      previous: {
        'a': _snap('a', remaining: '10'),
        'b': _snap('b', remaining: '20'),
      },
      ids: const ['a'],
    );

    expect(result.providerIds, ['b']);
  });

  test('a new snapshot without a baseline does not count as a decrease', () {
    final result = _resolve(
      current: {'b': _snap('b', remaining: '1')},
      previous: {'a': _snap('a')},
      ids: const ['a'],
    );

    expect(result.providerIds, ['a']);
  });

  test('status and fetchedAt changes alone do not count as decreases', () {
    final result = _resolve(
      current: {
        'a': _snap('a', status: ProviderUsageStatus.stale, fetchedAt: 200),
        'b': _snap('b', fetchedAt: 100),
      },
      previous: {'a': _snap('a'), 'b': _snap('b')},
      ids: const ['b'],
    );

    expect(result.providerIds, ['b']);
  });

  test('values from different primary fields are not compared', () {
    final result = _resolve(
      current: {
        'a': _snap('a', remaining: null, used: '1'),
        'b': _snap('b'),
      },
      previous: {
        'a': _snap('a', remaining: '10'),
        'b': _snap('b'),
      },
      ids: const ['b'],
    );

    expect(result.providerIds, ['b']);
  });

  test('invalid and duplicate stored IDs are removed', () {
    final result = _resolve(count: 2, ids: const [' b ', 'missing', 'b']);

    expect(result.providerIds, ['b', 'a']);
  });

  test('high precision decimals do not collapse small decreases', () {
    final result = _resolve(
      current: {
        'a': _snap('a', remaining: '99999999999999999999'),
        'b': _snap('b', remaining: '999999999999999999999'),
      },
      previous: {
        'a': _snap('a', remaining: '100000000000000000000'),
        'b': _snap('b', remaining: '1000000000000000000000'),
      },
      ids: const ['b'],
    );

    expect(result.providerIds, ['a']);
  });

  test('display count is clamped without discarding the configured count', () {
    final result = _resolve(providers: [_p('a'), _p('b')], count: 5);

    expect(result.providerCount, 5);
    expect(result.providerIds, ['a', 'b']);
  });
}
