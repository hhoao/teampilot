import 'package:test/test.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  group('HookEvent', () {
    test('has exactly 14 values in the canonical order', () {
      expect(HookEvent.values, hasLength(14));
      expect(HookEvent.values, <HookEvent>[
        HookEvent.sessionStart,
        HookEvent.sessionEnd,
        HookEvent.userPromptSubmit,
        HookEvent.preToolUse,
        HookEvent.postToolUse,
        HookEvent.postToolUseFailure,
        HookEvent.permissionRequest,
        HookEvent.stop,
        HookEvent.stopFailure,
        HookEvent.subagentStart,
        HookEvent.subagentStop,
        HookEvent.preCompact,
        HookEvent.notification,
        HookEvent.shellCommandRequest,
      ]);
    });

    test('isIntercepting is true for the 3 policy-bearing events only', () {
      expect(HookEvent.preToolUse.isIntercepting, isTrue);
      expect(HookEvent.permissionRequest.isIntercepting, isTrue);
      expect(HookEvent.shellCommandRequest.isIntercepting, isTrue);
      expect(HookEvent.stop.isIntercepting, isFalse);
      expect(HookEvent.sessionStart.isIntercepting, isFalse);
    });

    test('tryParse round-trips every value by name', () {
      for (final value in HookEvent.values) {
        expect(HookEvent.tryParse(value.name), same(value), reason: value.name);
      }
    });

    test('tryParse returns null for unknown / null / empty / wrong case', () {
      expect(HookEvent.tryParse(null), isNull);
      expect(HookEvent.tryParse(''), isNull);
      expect(HookEvent.tryParse('NotAnEvent'), isNull);
      expect(HookEvent.tryParse('PreToolUse'), isNull);
    });
  });

  group('HookCliSupport', () {
    test('const constructor exposes 3 fields with defaults', () {
      const bare = HookCliSupport(supported: false);
      expect(bare.supported, isFalse);
      expect(bare.approximate, isFalse);
      expect(bare.nativeEvent, isNull);
    });

    test('const constructor carries all 3 fields', () {
      const full = HookCliSupport(
        supported: true,
        approximate: true,
        nativeEvent: 'session.idle',
      );
      expect(full.supported, isTrue);
      expect(full.approximate, isTrue);
      expect(full.nativeEvent, 'session.idle');
    });
  });
}
