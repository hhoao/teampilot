import 'dart:io';

import 'package:path/path.dart' as p;

/// Directory the official Qoder CN installer owns under the user profile.
const qoderCnInstallDirName = '.qoder-cn';

/// Read-only filesystem view so the Windows install layout can be verified in
/// tests on any host.
abstract interface class QoderCnFileSystem {
  const factory QoderCnFileSystem.io() = _IoQoderCnFileSystem;

  bool fileExists(String path);

  String? readText(String path);

  List<String> listFileNames(String dirPath);
}

final class _IoQoderCnFileSystem implements QoderCnFileSystem {
  const _IoQoderCnFileSystem();

  @override
  bool fileExists(String path) => File(path).existsSync();

  @override
  String? readText(String path) {
    final file = File(path);
    if (!file.existsSync()) return null;
    try {
      return file.readAsStringSync();
    } on Object {
      return null;
    }
  }

  @override
  List<String> listFileNames(String dirPath) {
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return const [];
    try {
      return [
        for (final entity in dir.listSync(followLinks: false))
          p.basename(entity.path),
      ];
    } on Object {
      return const [];
    }
  }
}

/// Root of the CN install (`<home>/.qoder-cn`), or `null` without a home.
String? qoderCnInstallRoot({
  required String? homeDirectory,
  required bool isWindows,
}) {
  final home = homeDirectory?.trim() ?? '';
  if (home.isEmpty) return null;
  return _pathContext(isWindows).join(home, qoderCnInstallDirName);
}

/// Home directory preferred for the current platform.
String? qoderCnHomeDirectory({
  required bool isWindows,
  Map<String, String>? environment,
}) {
  final env = environment ?? Platform.environment;
  final home = env['HOME']?.trim() ?? '';
  final profile = env['USERPROFILE']?.trim() ?? '';
  final preferred = isWindows ? profile : home;
  final fallback = isWindows ? home : profile;
  if (preferred.isNotEmpty) return preferred;
  return fallback.isEmpty ? null : fallback;
}

/// Candidate executable paths for the CN build, most preferred first.
///
/// The official installer (both `install.sh` and `install.ps1`) delegates the
/// final placement to `qoderclicn install`, which writes:
///
/// ```text
/// <home>/.qoder-cn/
///   bin/qoderclicn/version.txt              currently installed version
///   bin/qoderclicn/qoderclicn-<v>.exe       versioned binary (Windows)
///   bin/qoderclicn/qoderclicn-<v>           versioned binary (POSIX)
///   entry/qodercn.cmd, entry/qoder-cn.cmd   cmd -> PowerShell dispatcher
/// ```
///
/// There is no `qoderclicn` `where`-visible entry, so a plain PATH lookup can
/// never resolve the CN build on Windows.
List<String> qoderCnExecutableCandidates({
  required String? homeDirectory,
  required bool isWindows,
  QoderCnFileSystem fs = const QoderCnFileSystem.io(),
}) {
  final root = qoderCnInstallRoot(
    homeDirectory: homeDirectory,
    isWindows: isWindows,
  );
  if (root == null) return const [];
  final context = _pathContext(isWindows);
  final binDir = context.join(root, 'bin', 'qoderclicn');
  final entryDir = context.join(root, 'entry');
  final extension = isWindows ? '.exe' : '';
  final currentVersion =
      fs.readText(context.join(binDir, 'version.txt'))?.trim() ?? '';

  final candidates = <String>[
    // `version.txt` is authoritative for what the installer last placed.
    if (currentVersion.isNotEmpty)
      context.join(binDir, 'qoderclicn-$currentVersion$extension'),
    // Any other versioned build, newest first, so an interrupted upgrade that
    // left `version.txt` stale still resolves.
    ..._versionedBuilds(
      binDir,
      extension: extension,
      fs: fs,
    ).map((name) => context.join(binDir, name)),
    if (isWindows) context.join(binDir, 'qoderclicn$extension'),
  ];

  if (isWindows) {
    // Dispatcher shims last: they spawn cmd -> PowerShell, which is a poor
    // stdio host for an ACP handshake.
    candidates
      ..add(context.join(entryDir, 'qodercn.cmd'))
      ..add(context.join(entryDir, 'qoder-cn.cmd'));
  } else {
    candidates
      ..add(context.join(entryDir, 'qodercn'))
      ..add(context.join(entryDir, 'qoder-cn'));
  }

  return List.unmodifiable(<String>{...candidates});
}

/// First candidate that exists on disk, or `null` when nothing is installed.
String? qoderCnInstalledExecutable({
  required String? homeDirectory,
  required bool isWindows,
  QoderCnFileSystem fs = const QoderCnFileSystem.io(),
}) {
  for (final candidate in qoderCnExecutableCandidates(
    homeDirectory: homeDirectory,
    isWindows: isWindows,
    fs: fs,
  )) {
    if (fs.fileExists(candidate)) return candidate;
  }
  return null;
}

/// Remote (POSIX) well-known probes for the CN install layout.
const qoderCnRemoteBinProbe =
    'sh -c \'for c in "\$HOME/.qoder-cn/bin/qoderclicn/qoderclicn" '
    '"\$HOME/.qoder-cn/entry/qodercn" "\$HOME/.qoder-cn/entry/qoder-cn"; do '
    'if [ -x "\$c" ]; then printf "%s\\n" "\$c"; exit 0; fi; done; exit 1\'';

/// Remote post-install locate: official CN install dir, then [fallbackScript]
/// (PATH probe + `~/.local/bin`).
String qoderCnPostInstallLocateScript({required String fallbackScript}) => '''
for candidate in "\$HOME/.qoder-cn/bin/qoderclicn/qoderclicn" \\
  "\$HOME/.qoder-cn/entry/qodercn" "\$HOME/.qoder-cn/entry/qoder-cn"; do
  if [ -x "\$candidate" ]; then
    printf '%s\\n' "\$candidate"
    exit 0
  fi
done
$fallbackScript''';

p.Context _pathContext(bool isWindows) => isWindows ? p.windows : p.posix;

Iterable<String> _versionedBuilds(
  String binDir, {
  required String extension,
  required QoderCnFileSystem fs,
}) {
  final prefix = 'qoderclicn-';
  final builds =
      fs
          .listFileNames(binDir)
          .where(
            (name) =>
                name.startsWith(prefix) &&
                name.length > prefix.length + extension.length &&
                name.endsWith(extension),
          )
          .map(
            (name) => (
              name: name,
              version: name.substring(
                prefix.length,
                name.length - extension.length,
              ),
            ),
          )
          .toList()
        ..sort((a, b) => _compareVersions(b.version, a.version));
  return builds.map((build) => build.name);
}

int _compareVersions(String left, String right) {
  final leftParts = left.split('.');
  final rightParts = right.split('.');
  for (var i = 0; i < leftParts.length && i < rightParts.length; i++) {
    final leftNumber = int.tryParse(leftParts[i]);
    final rightNumber = int.tryParse(rightParts[i]);
    if (leftNumber != null && rightNumber != null) {
      if (leftNumber != rightNumber) return leftNumber.compareTo(rightNumber);
      continue;
    }
    final compared = leftParts[i].compareTo(rightParts[i]);
    if (compared != 0) return compared;
  }
  return leftParts.length.compareTo(rightParts.length);
}
