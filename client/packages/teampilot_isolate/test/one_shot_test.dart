import 'dart:isolate';
import 'dart:typed_data';

import 'package:teampilot_isolate/teampilot_isolate.dart';
import 'package:test/test.dart';

int _sum(List<int> values) => values.fold(0, (a, b) => a + b);

void main() {
  test('runs the computation and returns its result', () async {
    expect(await runCompute(() => _sum([1, 2, 3])), 6);
  });

  test('propagates computation errors', () async {
    await expectLater(
      runCompute<int>(() => throw StateError('boom')),
      throwsA(isA<StateError>()),
    );
  });

  test('accepts transferable bytes without copying them', () async {
    final payload = TransferableTypedData.fromList([
      Uint8List.fromList([1, 2, 3]),
    ]);
    final result = await runCompute(() {
      final bytes = payload.materialize().asUint8List();
      return bytes.fold<int>(0, (sum, value) => sum + value);
    });
    expect(result, 6);
  });
}
