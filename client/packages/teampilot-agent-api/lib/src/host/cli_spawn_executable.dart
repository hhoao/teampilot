import 'dart:io';

import 'package:path/path.dart' as p;

/// Product data directory name under the user's share dir.
const teampilotAppDataDirName = 'com.hhoa.teampilot';

/// Thrown when a CLI cannot be turned into something the OS can actually
/// start.
///
/// Extends [ProcessException] so existing `on ProcessException` handlers keep
/// working, but overrides [toString] so UIs can show the sentence instead of
/// a stack-shaped debug dump.
final class CliExecutableNotFoundException extends ProcessException {
  CliExecutableNotFoundException(
    String executable, {
    this.searched = const [],
    String? message,
  }) : super(
         executable,
         const [],
         message ?? 'CLI executable "$executable" was not found',
         2,
       );

  /// Directories (bare name) or sibling candidates (path) that were probed.
  final List<String> searched;

  @override
  String toString() {
    // Keep this short: it is rendered inside the login terminal overlay.
    final where = searched.isEmpty
        ? ''
        : ' (searched ${searched.length} location'
              '${searched.length == 1 ? '' : 's'})';
    return '$message$where. Install the CLI or set its executable path in '
        'Settings.';
  }
}

/// Turns a CLI name into a string the local OS can spawn.
///
/// **Windows cannot run a bare command name the way a shell does.**
/// `CreateProcess("claude")` only appends `.exe`, never `PATHEXT`, so an
/// npm-installed `claude.cmd`, a vendor binary outside `PATH`, or anything
/// without a native extension fails with `ERROR_FILE_NOT_FOUND` (Win32 2) —
/// which surfaces as an opaque `Failed to create PTY` deep in the terminal
/// layer. Every local spawn resolves through here first, so that class of bug
/// fails once, early, with an actionable message.
///
/// POSIX deliberately returns the input unchanged: `execve`/`execvp` handles
/// `PATH` and shebangs itself, and path probing there would duplicate (and
/// second-guess) the login-shell `PATH` the PTY child receives.
final class CliSpawnPath {
  const CliSpawnPath({this.environment, this.isWindows, this.fileExists});

  /// Environment the child will run with; defaults to [Platform.environment].
  /// Only `PATH` / `PATHEXT` are read.
  final Map<String, String>? environment;

  /// Test seam; defaults to [Platform.isWindows].
  final bool? isWindows;

  /// Test seam; defaults to `File(path).existsSync()`.
  final bool Function(String path)? fileExists;

  static const CliSpawnPath platform = CliSpawnPath();

  /// Extensions `CreateProcess` can start directly.
  static const List<String> nativeExtensions = ['.exe', '.cmd', '.bat', '.com'];

  bool get _windows => isWindows ?? Platform.isWindows;

  /// Returns a spawnable path, or `null` when this host cannot start
  /// [executable]. Non-throwing counterpart of [resolve].
  String? tryResolve(String executable) {
    final name = executable.trim();
    if (name.isEmpty) return null;
    if (!_windows) return name;
    if (_looksLikePath(name)) return _resolvePathLike(name);
    return _searchPath(name);
  }

  /// Returns a spawnable path, or throws [CliExecutableNotFoundException].
  String resolve(String executable) {
    final name = executable.trim();
    final resolved = tryResolve(name);
    if (resolved != null) return resolved;
    throw CliExecutableNotFoundException(name, searched: searchBasis(name));
  }

  /// What [tryResolve] looked at — used for the failure message.
  List<String> searchBasis(String executable) {
    final name = executable.trim();
    if (name.isEmpty || !_windows) return const [];
    if (_looksLikePath(name)) {
      final ext = p.extension(name).toLowerCase();
      if (nativeExtensions.contains(ext)) return [name];
      return [name, for (final e in _extensionOrder()) '$name$e'];
    }
    return _pathDirectories();
  }

  /// Absolute path inside `PATH` (or a native-extension sibling of an explicit
  /// path), or `null`.
  String? _resolvePathLike(String path) {
    final ctx = p.windows;
    final ext = ctx.extension(path).toLowerCase();
    if (nativeExtensions.contains(ext)) {
      return _exists(path) ? path : null;
    }
    for (final candidateExt in _extensionOrder()) {
      final candidate = '$path$candidateExt';
      if (_exists(candidate)) return candidate;
    }
    return null;
  }

  /// Shell-equivalent lookup: for each `PATH` entry, try every runnable
  /// extension before moving on (Windows searches directory-major).
  String? _searchPath(String name) {
    final ctx = p.windows;
    final hasNativeExt = nativeExtensions.contains(
      ctx.extension(name).toLowerCase(),
    );
    final names = hasNativeExt
        ? [name]
        : [for (final ext in _extensionOrder()) '$name$ext'];
    for (final dir in _pathDirectories()) {
      for (final candidate in names) {
        final resolved = ctx.join(dir, candidate);
        if (_exists(resolved)) return resolved;
      }
    }
    return null;
  }

  List<String> _pathDirectories() {
    final raw = _pathVariable();
    final dirs = <String>[];
    for (final entry in raw.split(';')) {
      var dir = entry.trim();
      if (dir.isEmpty) continue;
      if (dir.length >= 2 && dir.startsWith('"') && dir.endsWith('"')) {
        dir = dir.substring(1, dir.length - 1).trim();
      }
      if (dir.isEmpty) continue;
      dirs.add(dir);
    }
    return dirs;
  }

  /// `PATH` from the spawn environment when it carries one, else the app's.
  ///
  /// Callers often pass a *partial* environment (HOME/config-dir overrides) and
  /// rely on the process inheriting the rest, so an absent `PATH` must not be
  /// read as "no PATH at all".
  String _pathVariable() {
    final env = environment;
    if (env != null) {
      final value = env['PATH'] ?? env['Path'];
      if (value != null && value.trim().isNotEmpty) return value;
    }
    return Platform.environment['PATH'] ?? Platform.environment['Path'] ?? '';
  }

  /// `PATHEXT` order, restricted to what [CreateProcess] can start.
  List<String> _extensionOrder() {
    final order = <String>[];
    final env = environment;
    final raw = env?['PATHEXT'] ?? Platform.environment['PATHEXT'] ?? '';
    for (final token in raw.split(';')) {
      final ext = token.trim().toLowerCase();
      if (ext.isEmpty || !nativeExtensions.contains(ext)) continue;
      if (!order.contains(ext)) order.add(ext);
    }
    for (final ext in nativeExtensions) {
      if (!order.contains(ext)) order.add(ext);
    }
    return order;
  }

  bool _exists(String path) {
    final probe = fileExists;
    if (probe != null) return probe(path);
    try {
      return File(path).existsSync();
    } on FileSystemException {
      return false;
    }
  }
}

/// Normalizes a CLI name into a spawnable path for the current host.
///
/// Returns [executable] unchanged when this host can start it as-is, and
/// throws [CliExecutableNotFoundException] when it cannot. Prefer this over
/// handing a raw name to `Pty.start` / `Process.start`.
String resolveCliSpawnExecutable(
  String executable, {
  Map<String, String>? environment,
}) {
  return CliSpawnPath(environment: environment).resolve(executable);
}

/// Non-throwing [resolveCliSpawnExecutable]; `null` when not spawnable.
String? tryResolveCliSpawnExecutable(
  String executable, {
  Map<String, String>? environment,
}) {
  return CliSpawnPath(environment: environment).tryResolve(executable);
}

bool _looksLikePath(String executable) =>
    executable.contains('/') ||
    executable.contains(r'\') ||
    executable.contains(':');
