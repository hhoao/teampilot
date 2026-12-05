import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('windows ↔ msys', () {
    test('drive paths round-trip through Git Bash spelling', () {
      expect(
        PathProjection.windowsToMsys(r'C:\Users\haung\app'),
        '/c/Users/haung/app',
      );
      expect(
        PathProjection.windowsToMsys('C:/Users/haung/app'),
        '/c/Users/haung/app',
      );
      expect(PathProjection.windowsToMsys(r'C:\'), '/c');
      expect(
        PathProjection.msysToWindows('/c/Users/haung/app'),
        r'C:\Users\haung\app',
      );
      expect(PathProjection.msysToWindows('/c'), r'C:\');
    });

    test('UNC paths round-trip', () {
      expect(
        PathProjection.windowsToMsys(r'\\server\share\app'),
        '//server/share/app',
      );
      expect(
        PathProjection.msysToWindows('//server/share/app'),
        r'\\server\share\app',
      );
    });

    test('/mnt/<drive> is WSL, not MSYS', () {
      expect(PathProjection.msysToWindows('/mnt/c/Users'), isNull);
      expect(PathProjection.wslToWindows('/mnt/c/Users'), r'C:\Users');
    });
  });

  group('windows ↔ wsl', () {
    test('drive paths round-trip through WSL spelling', () {
      expect(PathProjection.windowsToWsl(r'D:\data'), '/mnt/d/data');
      expect(PathProjection.wslToWindows('/mnt/d/data'), r'D:\data');
      expect(PathProjection.windowsToWsl(r'D:\'), '/mnt/d');
    });
  });

  group('spell', () {
    test('one addressing, three process dialects', () {
      const windows = r'C:\Users\haung';
      expect(
        PathProjection.spell(
          windows,
          addressing: PathAddressing.windows,
          dialect: PathDialect.windows,
        ),
        windows,
      );
      expect(
        PathProjection.spell(
          windows,
          addressing: PathAddressing.windows,
          dialect: PathDialect.msys,
        ),
        '/c/Users/haung',
      );
      expect(
        PathProjection.spell(
          windows,
          addressing: PathAddressing.windows,
          dialect: PathDialect.wsl,
        ),
        '/mnt/c/Users/haung',
      );
    });

    test('a posix plane only speaks posix', () {
      expect(
        PathProjection.spell(
          '/home/me',
          addressing: PathAddressing.posix,
          dialect: PathDialect.posix,
        ),
        '/home/me',
      );
      for (final dialect in [
        PathDialect.windows,
        PathDialect.msys,
        PathDialect.wsl,
      ]) {
        expect(
          () => PathProjection.spell(
            '/home/me',
            addressing: PathAddressing.posix,
            dialect: dialect,
          ),
          throwsArgumentError,
          reason: '${dialect.name} cannot address a POSIX plane',
        );
      }
    });

    test('a windows plane cannot be addressed by a POSIX process', () {
      expect(
        () => PathProjection.spell(
          r'C:\work',
          addressing: PathAddressing.windows,
          dialect: PathDialect.posix,
        ),
        throwsArgumentError,
      );
    });
  });

  group('resolve', () {
    test('reads a dialect-spelled path back into addressing', () {
      expect(
        PathProjection.resolve(
          '/c/Users/haung',
          dialect: PathDialect.msys,
          addressing: PathAddressing.windows,
        ),
        r'C:\Users\haung',
      );
      expect(
        PathProjection.resolve(
          '/mnt/c/Users/haung',
          dialect: PathDialect.wsl,
          addressing: PathAddressing.windows,
        ),
        r'C:\Users\haung',
      );
      expect(
        PathProjection.resolve(
          '/home/me',
          dialect: PathDialect.posix,
          addressing: PathAddressing.posix,
        ),
        '/home/me',
      );
    });

    test('rejects spellings that do not belong to the dialect', () {
      expect(
        () => PathProjection.resolve(
          '/mnt/c/Users',
          dialect: PathDialect.msys,
          addressing: PathAddressing.windows,
        ),
        throwsArgumentError,
      );
    });
  });

  group('addressingVariants', () {
    test('covers every spelling a Windows CLI may have written', () {
      final variants = PathProjection.addressingVariants(
        r'C:\Users\haung',
        addressing: PathAddressing.windows,
      ).toList();
      expect(variants, containsAll([r'C:\Users\haung', 'C:/Users/haung']));
      expect(variants, contains('/c/Users/haung'));
      expect(variants, contains('/mnt/c/Users/haung'));
      expect(variants, hasLength(4));
    });

    test('a POSIX plane has exactly one spelling', () {
      expect(
        PathProjection.addressingVariants(
          '/home/me',
          addressing: PathAddressing.posix,
        ),
        ['/home/me'],
      );
    });

    test('empty input yields no variants', () {
      expect(
        PathProjection.addressingVariants(
          '  ',
          addressing: PathAddressing.windows,
        ),
        isEmpty,
      );
    });
  });

  test('plans carry no path convention at all', () {
    final plan = ApplyPlan(
      workRoot: RootedPath.inPlane(
        r'C:\config',
        addressing: PathAddressing.windows,
      ),
      operations: const [],
    );
    expect(plan.toJson().containsKey('pathStyle'), isFalse);
    expect(
      PlanCanonicalCodec.decode(
        PlanCanonicalCodec.encode(plan),
        addressing: PathAddressing.windows,
      ).workRoot.canonical,
      r'C:\config',
    );
  });
}
