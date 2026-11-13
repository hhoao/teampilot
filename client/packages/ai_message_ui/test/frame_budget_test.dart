import 'package:ai_message_ui/src/frame_budget.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('has headroom until the recent p90 exceeds the soft budget', () {
    final budget = FrameBudget(softBudget: const Duration(milliseconds: 12));
    expect(budget.hasHeadroom, isTrue);
    for (var i = 0; i < 5; i++) {
      budget.record(const Duration(milliseconds: 4));
    }
    expect(budget.hasHeadroom, isTrue);
    for (var i = 0; i < 5; i++) {
      budget.record(const Duration(milliseconds: 40));
    }
    expect(budget.hasHeadroom, isFalse);
  });

  test('only the most recent window counts', () {
    final budget = FrameBudget(
      softBudget: const Duration(milliseconds: 12),
      window: 4,
    );
    for (var i = 0; i < 4; i++) {
      budget.record(const Duration(milliseconds: 40));
    }
    expect(budget.hasHeadroom, isFalse);
    for (var i = 0; i < 8; i++) {
      budget.record(const Duration(milliseconds: 3));
    }
    expect(budget.hasHeadroom, isTrue);
    budget.reset();
    expect(budget.hasHeadroom, isTrue);
  });
}
