import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('SymlinkTarget.parse', () {
    test('keeps a relative body relative and canonical', () {
      for (final spelled in ['shared', 'a/b']) {
        final target = SymlinkTarget.parse(
          spelled,
          addressing: PathAddressing.posix,
        );
        expect(target, isA<RelativeSymlinkTarget>(), reason: spelled);
        expect(target.canonical, spelled);
      }
    });

    test('canonicalises an absolute body on a Windows plane', () {
      final target = SymlinkTarget.parse(
        'C:/ext/x',
        addressing: PathAddressing.windows,
      );
      expect(target, isA<AbsoluteSymlinkTarget>());
      expect(target.canonical, r'C:\ext\x');
      expect(
        (target as AbsoluteSymlinkTarget).value.addressing,
        PathAddressing.windows,
      );
    });

    test('keeps an absolute body as spelled on a POSIX plane', () {
      final target = SymlinkTarget.parse(
        '/ext/x',
        addressing: PathAddressing.posix,
      );
      expect(target, isA<AbsoluteSymlinkTarget>());
      expect(target.canonical, '/ext/x');
    });

    test('rejects a body with a dot segment on both planes', () {
      for (final addressing in PathAddressing.values) {
        for (final spelled in ['../up', 'a/../b']) {
          expect(
            () => SymlinkTarget.parse(spelled, addressing: addressing),
            throwsA(isA<PathFormatException>()),
            reason: '${addressing.name}: $spelled',
          );
        }
      }
    });

    test('rejects a Windows-absolute body on a POSIX plane', () {
      // The accepted set must not widen: this body used to be rejected by the
      // sandbox, and the POSIX plane cannot read it either way.
      expect(
        () =>
            SymlinkTarget.parse(r'C:\ext\x', addressing: PathAddressing.posix),
        throwsA(isA<PathFormatException>()),
      );
    });

    test('rejects an empty body', () {
      expect(
        () => SymlinkTarget.parse('', addressing: PathAddressing.posix),
        throwsA(isA<PathFormatException>()),
      );
    });

    test('values compare by their path value', () {
      expect(
        SymlinkTarget.parse('shared', addressing: PathAddressing.posix),
        SymlinkTarget.parse('shared', addressing: PathAddressing.posix),
      );
      expect(
        SymlinkTarget.parse('C:/ext/x', addressing: PathAddressing.windows),
        SymlinkTarget.parse(r'C:\ext\x', addressing: PathAddressing.windows),
      );
      expect(
        SymlinkTarget.parse('shared', addressing: PathAddressing.posix),
        isNot(SymlinkTarget.parse('/shared', addressing: PathAddressing.posix)),
      );
    });
  });
}
