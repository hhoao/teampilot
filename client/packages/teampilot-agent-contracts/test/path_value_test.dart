import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('RelativePath.parse', () {
    test('accepts both separators on a Windows plane', () {
      final forward = RelativePath.parse(
        'docs/a.md',
        addressing: PathAddressing.windows,
      );
      final backward = RelativePath.parse(
        r'docs\a.md',
        addressing: PathAddressing.windows,
      );
      expect(forward.segments, ['docs', 'a.md']);
      expect(backward, forward);
      expect(forward.canonical, 'docs/a.md');
    });

    test('rejects a POSIX path that was spelled for Windows', () {
      expect(
        () => RelativePath.parse(r'docs\a.md', addressing: PathAddressing.posix),
        throwsA(isA<PathFormatException>()),
      );
    });

    for (final spelled in [
      '',
      '/abs',
      r'C:\abs',
      r'\\server\share',
      'a//b',
      'a/./b',
      'a/../b',
      '../up',
      'a/',
    ]) {
      test('rejects "$spelled"', () {
        expect(
          () => RelativePath.parse(spelled, addressing: PathAddressing.posix),
          throwsA(isA<PathFormatException>()),
        );
      });
    }

    test('rejects a drive-relative path on a Windows plane', () {
      expect(
        () => RelativePath.parse('C:x', addressing: PathAddressing.windows),
        throwsA(isA<PathFormatException>()),
      );
    });

    test('rejects a drive-letter prefix on a POSIX plane too', () {
      // A colon is legal in a POSIX filename, but a single-letter drive prefix
      // in a plan path can only come from a producer that spelled it for
      // Windows. The old sandbox check rejected both planes; keep that.
      expect(
        () => RelativePath.parse('C:x', addressing: PathAddressing.posix),
        throwsA(isA<PathFormatException>()),
      );
    });

    test('rejects a Windows device name, but only on a Windows plane', () {
      expect(
        () => RelativePath.parse('con.txt', addressing: PathAddressing.windows),
        throwsA(isA<PathFormatException>()),
      );
      expect(
        RelativePath.parse('con.txt', addressing: PathAddressing.posix).segments,
        ['con.txt'],
      );
    });

    test('parent and child move one name at a time', () {
      final path = RelativePath.parse(
        'a/b/c',
        addressing: PathAddressing.posix,
      );
      expect(path.parent?.canonical, 'a/b');
      expect(path.parent?.parent?.parent, isNull);
      expect(path.child('d').canonical, 'a/b/c/d');
      expect(() => path.child('d/e'), throwsA(isA<PathFormatException>()));
      expect(() => path.child('..'), throwsA(isA<PathFormatException>()));
    });
  });

  group('RootedPath.inPlane', () {
    test('splits a drive-rooted path', () {
      final path = RootedPath.inPlane(
        r'C:\Users\me',
        addressing: PathAddressing.windows,
      );
      expect(path.root, r'C:\');
      expect(path.segments, ['Users', 'me']);
      expect(path.canonical, r'C:\Users\me');
    });

    test('splits a UNC path without inventing a trailing separator', () {
      final path = RootedPath.inPlane(
        r'\\server\share\a\b',
        addressing: PathAddressing.windows,
      );
      expect(path.root, r'\\server\share');
      expect(path.segments, ['a', 'b']);
      expect(path.canonical, r'\\server\share\a\b');
    });

    test('splits a POSIX path', () {
      final path = RootedPath.inPlane(
        '/home/u/proj',
        addressing: PathAddressing.posix,
      );
      expect(path.root, '/');
      expect(path.segments, ['home', 'u', 'proj']);
      expect(path.canonical, '/home/u/proj');
    });

    test('normalizes separators and dot segments', () {
      final path = RootedPath.inPlane(
        r'C:/Users//me/../me/docs',
        addressing: PathAddressing.windows,
      );
      expect(path.canonical, r'C:\Users\me\docs');
    });

    test('keeps a bare root addressable', () {
      expect(
        RootedPath.inPlane(r'C:\', addressing: PathAddressing.windows).canonical,
        r'C:\',
      );
      expect(
        RootedPath.inPlane('/', addressing: PathAddressing.posix).isRoot,
        isTrue,
      );
    });

    for (final spelled in ['', 'rel/path', r'C:rel', r'\\?\C:\x']) {
      test('rejects "$spelled"', () {
        expect(
          () => RootedPath.inPlane(
            spelled,
            addressing: PathAddressing.windows,
          ),
          throwsA(isA<PathFormatException>()),
        );
      });
    }
  });

  group('RootedPath comparisons', () {
    final root = RootedPath.inPlane(
      r'C:\Users\me',
      addressing: PathAddressing.windows,
    );

    test('folds case on Windows and not on POSIX', () {
      expect(
        root,
        RootedPath.inPlane(r'c:\users\ME', addressing: PathAddressing.windows),
      );
      expect(
        RootedPath.inPlane('/home/u', addressing: PathAddressing.posix),
        isNot(
          RootedPath.inPlane('/home/U', addressing: PathAddressing.posix),
        ),
      );
    });

    test('contains is segment-based, not a string prefix', () {
      expect(
        root.contains(
          RootedPath.inPlane(r'C:\Users\me\docs', addressing: PathAddressing.windows),
        ),
        isTrue,
      );
      expect(
        root.contains(
          RootedPath.inPlane(r'C:\Users\ME\DOCS', addressing: PathAddressing.windows),
        ),
        isTrue,
      );
      expect(
        RootedPath.inPlane(r'C:\Users\m', addressing: PathAddressing.windows)
            .contains(root),
        isFalse,
      );
      expect(root.contains(root), isTrue);
      expect(
        root.contains(
          RootedPath.inPlane(r'D:\Users\me', addressing: PathAddressing.windows),
        ),
        isFalse,
      );
      expect(
        root.contains(
          RootedPath.inPlane(
            r'\\server\share\me',
            addressing: PathAddressing.windows,
          ),
        ),
        isFalse,
      );
    });

    test('relativeTo returns names below the ancestor', () {
      final child = RootedPath.inPlane(
        r'C:\Users\me\docs\a.md',
        addressing: PathAddressing.windows,
      );
      expect(child.relativeTo(root)?.canonical, 'docs/a.md');
      expect(child.relativeTo(child), isNull);
      expect(root.relativeTo(child), isNull);
    });

    test('child joins by segment, never by string concatenation', () {
      final child = root.child(
        RelativePath.parse('docs/a.md', addressing: PathAddressing.windows),
      );
      expect(child.canonical, r'C:\Users\me\docs\a.md');
      expect(child.segments, ['Users', 'me', 'docs', 'a.md']);
    });

    test('parent stops at the root', () {
      var path = RootedPath.inPlane(
        r'C:\Users',
        addressing: PathAddressing.windows,
      );
      expect(path.parent?.canonical, r'C:\');
      path = path.parent!;
      expect(path.parent, isNull);
    });
  });

  group('RootedPath rendering', () {
    final root = RootedPath.inPlane(
      r'C:\Users\me\proj',
      addressing: PathAddressing.windows,
    );

    test('renders each dialect of the same Windows plane', () {
      expect(root.render(PathDialect.windows), r'C:\Users\me\proj');
      expect(root.render(PathDialect.msys), '/c/Users/me/proj');
      expect(root.render(PathDialect.wsl), '/mnt/c/Users/me/proj');
    });

    test('refuses a POSIX process on a Windows plane', () {
      expect(
        () => root.render(PathDialect.posix),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('parses a dialect spelling back into the same value', () {
      expect(
        RootedPath.parse(
          '/c/Users/me/proj',
          addressing: PathAddressing.windows,
          dialect: PathDialect.msys,
        ),
        root,
      );
      expect(root.render(PathDialect.msys).isNotEmpty, isTrue);
    });

    test('renders a POSIX plane as itself', () {
      final posix = RootedPath.inPlane(
        '/home/u/proj',
        addressing: PathAddressing.posix,
      );
      expect(posix.render(PathDialect.posix), '/home/u/proj');
      expect(
        () => posix.render(PathDialect.msys),
        throwsA(isA<ArgumentError>()),
      );
    });
  });
}
