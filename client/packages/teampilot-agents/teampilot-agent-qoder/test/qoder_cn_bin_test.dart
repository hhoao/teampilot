import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_qoder/teampilot_agent_qoder.dart';

void main() {
  // The `qoderclicn install` subcommand owns this layout; `where qoderclicn`
  // can never resolve it on Windows because no such entry is ever written.
  const home = r'C:\Users\alice';
  final winRoot = p.windows.join(home, '.qoder-cn');
  final winBinDir = p.windows.join(winRoot, 'bin', 'qoderclicn');
  final winEntryDir = p.windows.join(winRoot, 'entry');

  group('Windows install layout', () {
    test('resolves the versioned binary named by version.txt first', () {
      final fs = _FakeFs(
        files: {
          p.windows.join(winBinDir, 'version.txt'): '1.1.102\n',
          p.windows.join(winBinDir, 'qoderclicn-1.1.102.exe'): '',
          p.windows.join(winBinDir, 'qoderclicn-1.0.9.exe'): '',
          p.windows.join(winEntryDir, 'qodercn.cmd'): '',
        },
        dirs: {
          winBinDir: [
            'version.txt',
            'qoderclicn-1.1.102.exe',
            'qoderclicn-1.0.9.exe',
          ],
          winEntryDir: ['qodercn.cmd'],
        },
      );

      expect(
        qoderCnInstalledExecutable(
          homeDirectory: home,
          isWindows: true,
          fs: fs,
        ),
        p.windows.join(winBinDir, 'qoderclicn-1.1.102.exe'),
      );
    });

    test('falls back to the newest versioned build without version.txt', () {
      final fs = _FakeFs(
        files: {
          p.windows.join(winBinDir, 'qoderclicn-1.0.9.exe'): '',
          p.windows.join(winBinDir, 'qoderclicn-1.1.102.exe'): '',
          p.windows.join(winBinDir, 'qoderclicn-1.1.2.exe'): '',
        },
        dirs: {
          winBinDir: [
            'qoderclicn-1.0.9.exe',
            'qoderclicn-1.1.102.exe',
            'qoderclicn-1.1.2.exe',
          ],
        },
      );

      expect(
        qoderCnInstalledExecutable(
          homeDirectory: home,
          isWindows: true,
          fs: fs,
        ),
        p.windows.join(winBinDir, 'qoderclicn-1.1.102.exe'),
      );
    });

    test('falls back to the cmd dispatcher when no exe is present', () {
      final fs = _FakeFs(
        files: {p.windows.join(winEntryDir, 'qoder-cn.cmd'): ''},
        dirs: {
          winEntryDir: ['qoder-cn.cmd'],
        },
      );

      expect(
        qoderCnInstalledExecutable(
          homeDirectory: home,
          isWindows: true,
          fs: fs,
        ),
        p.windows.join(winEntryDir, 'qoder-cn.cmd'),
      );
    });

    test('returns null when nothing was installed', () {
      final fs = _FakeFs();

      expect(
        qoderCnExecutableCandidates(
          homeDirectory: home,
          isWindows: true,
          fs: fs,
        ),
        isNotEmpty,
      );
      expect(
        qoderCnInstalledExecutable(
          homeDirectory: home,
          isWindows: true,
          fs: fs,
        ),
        isNull,
      );
    });
  });

  group('POSIX install layout', () {
    const posixHome = '/home/alice';
    final posixBinDir = p.posix.join(
      posixHome,
      '.qoder-cn',
      'bin',
      'qoderclicn',
    );

    test('prefers the versioned binary then the entry shim', () {
      final fs = _FakeFs(
        files: {
          p.posix.join(posixBinDir, 'version.txt'): '1.1.102',
          p.posix.join(posixBinDir, 'qoderclicn-1.1.102'): '',
        },
        dirs: {
          posixBinDir: ['version.txt', 'qoderclicn-1.1.102'],
        },
      );

      expect(
        qoderCnInstalledExecutable(
          homeDirectory: posixHome,
          isWindows: false,
          fs: fs,
        ),
        p.posix.join(posixBinDir, 'qoderclicn-1.1.102'),
      );
    });
  });

  test('without a home directory there are no candidates', () {
    expect(
      qoderCnExecutableCandidates(homeDirectory: '  ', isWindows: true),
      isEmpty,
    );
    expect(
      qoderCnInstalledExecutable(homeDirectory: null, isWindows: false),
      isNull,
    );
  });

  test('post-install locate script probes the CN install dir first', () {
    final script = qoderCnPostInstallLocateScript(fallbackScript: 'fallback');

    expect(script, contains(r'$HOME/.qoder-cn/bin/qoderclicn/qoderclicn'));
    expect(script.indexOf('.qoder-cn'), lessThan(script.indexOf('fallback')));
  });
}

final class _FakeFs implements QoderCnFileSystem {
  _FakeFs({Map<String, String>? files, Map<String, List<String>>? dirs})
    : _files = files ?? const {},
      _dirs = dirs ?? const {};

  final Map<String, String> _files;
  final Map<String, List<String>> _dirs;

  @override
  bool fileExists(String path) => _files.containsKey(path);

  @override
  String? readText(String path) => _files[path];

  @override
  List<String> listFileNames(String dirPath) => _dirs[dirPath] ?? const [];
}
