import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/storage/runtime_locks.dart';

void main() {
  test('pool returns one shared LockPool per namespace', () {
    final locks = RuntimeLocks();
    expect(identical(locks.pool('a'), locks.pool('a')), isTrue);
    expect(identical(locks.pool('a'), locks.pool('b')), isFalse);
  });

  test('helper returns one instance per helper type', () {
    final locks = RuntimeLocks();
    expect(
      identical(locks.helper(_Counter.new), locks.helper(_Counter.new)),
      isTrue,
    );
    expect(locks.helper(_Counter.new), isA<_Counter>());
  });

  test('separate registries stay isolated', () {
    final first = RuntimeLocks();
    final second = RuntimeLocks();
    expect(identical(first.pool('a'), second.pool('a')), isFalse);
    expect(
      identical(first.helper(_Counter.new), second.helper(_Counter.new)),
      isFalse,
    );
  });
}

class _Counter {}
