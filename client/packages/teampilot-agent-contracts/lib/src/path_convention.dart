import 'package:path/path.dart' as p;

/// How a storage plane addresses bytes.
///
/// Addressing is a property of the filesystem that owns the files, never of a
/// plan, an intent, or a request. A layer that does not own the files cannot
/// know the addressing, so it must ask the owning [`AgentFileSystem`] instead of
/// inferring it from the shape of a string — inferring silently mis-joins paths
/// when the guess is wrong.
enum PathAddressing { windows, posix }

/// How a process spells paths in argv, environment, and config files.
///
/// This is deliberately a *second* axis, not a refinement of
/// [PathAddressing]: on Windows the same NTFS volume is addressable as
/// `C:\Users\me` by a native process ([windows]), as `/c/Users/me` by Git Bash
/// / MSYS2 ([msys]), and as `/mnt/c/Users/me` inside WSL ([wsl]). A plan that
/// carries only one of these facts cannot describe a Git Bash session.
enum PathDialect { windows, msys, wsl, posix }

/// The single conversion point between addressing and process dialect.
///
/// Every path that crosses a process boundary (spawn argv, child environment,
/// hook command strings, config files read by the CLI) must go through here.
/// Mismatched axis pairs throw instead of passing through unchanged: silently
/// handing a Windows path to a POSIX-addressed plane is exactly the bug class
/// this type exists to make impossible.
final class PathProjection {
  const PathProjection._();

  static final RegExp _drive = RegExp(r'^([A-Za-z]):(?:[\\/](.*))?$');
  static final RegExp _unc = RegExp(
    r'^\\\\([^\\/]+)[\\/]([^\\/]+)(?:[\\/](.*))?$',
  );
  static final RegExp _msys = RegExp(r'^/([A-Za-z])(?:/(.*))?$');
  static final RegExp _wsl = RegExp(r'^/mnt/([A-Za-z])(?:/(.*))?$');
  static final RegExp _wslUnc = RegExp(
    r'^\\+(?:wsl\.localhost|wsl\$)\\[^\\]+\\(.+)$',
    caseSensitive: false,
  );

  /// Spells [path], addressed by [addressing], the way [dialect] expects it.
  static String spell(
    String path, {
    required PathAddressing addressing,
    required PathDialect dialect,
  }) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return trimmed;
    switch (addressing) {
      case PathAddressing.windows:
        final windows = normalizeWindows(trimmed);
        return switch (dialect) {
          PathDialect.windows => windows,
          PathDialect.msys => _required(
            windowsToMsys(windows),
            windows,
            dialect,
          ),
          PathDialect.wsl => _required(
            windowsToWsl(windows),
            windows,
            dialect,
          ),
          PathDialect.posix => throw ArgumentError.value(
            dialect,
            'dialect',
            'A POSIX process cannot address a Windows plane; '
                'use PathDialect.msys or PathDialect.wsl',
          ),
        };
      case PathAddressing.posix:
        final posix = normalizePosix(trimmed);
        return switch (dialect) {
          PathDialect.posix => posix,
          PathDialect.windows ||
          PathDialect.msys ||
          PathDialect.wsl => throw ArgumentError.value(
            dialect,
            'dialect',
            'A Win32/MSYS/WSL process cannot address a POSIX plane',
          ),
        };
    }
  }

  /// A spelling the target dialect cannot express is an error, not a fallback.
  ///
  /// Returning the Windows form here is how Git Bash ends up receiving
  /// `C:\Users\me` and quietly doing something else — the failure this model
  /// exists to make impossible. `RootedPath.render` only ever passes a
  /// `canonical` value, which is always convertible; a `null` here means a
  /// caller handed in a string that was never a valid path on the plane.
  static String _required(
    String? spelled,
    String path,
    PathDialect dialect,
  ) {
    if (spelled == null) {
      throw ArgumentError.value(
        path,
        'path',
        'Cannot be spelled for ${dialect.name} on this plane',
      );
    }
    return spelled;
  }

  /// Inverse of [spell]: reads a [dialect]-spelled path back into [addressing].
  static String resolve(
    String path, {
    required PathDialect dialect,
    required PathAddressing addressing,
  }) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return trimmed;
    switch (dialect) {
      case PathDialect.windows:
        if (addressing != PathAddressing.windows) {
          throw ArgumentError.value(
            dialect,
            'dialect',
            'A Win32 path cannot address a POSIX plane',
          );
        }
        return normalizeWindows(trimmed);
      case PathDialect.msys:
        final windows = msysToWindows(trimmed);
        if (windows == null || addressing != PathAddressing.windows) {
          throw ArgumentError.value(
            path,
            'path',
            'Not an MSYS path on a Windows plane',
          );
        }
        return windows;
      case PathDialect.wsl:
        final windows = wslToWindows(trimmed);
        if (windows == null || addressing != PathAddressing.windows) {
          throw ArgumentError.value(
            path,
            'path',
            'Not a WSL path on a Windows plane',
          );
        }
        return windows;
      case PathDialect.posix:
        if (addressing != PathAddressing.posix) {
          throw ArgumentError.value(
            dialect,
            'dialect',
            'A POSIX path cannot address a Windows plane',
          );
        }
        return normalizePosix(trimmed);
    }
  }

  /// Every spelling of the same file on an [addressing] plane.
  ///
  /// Use this when *reading* keys written by someone else (a CLI's own trust
  /// store, metadata JSON) — the writer picked one spelling and we cannot know
  /// which. Never use it when *writing*: emit the one spelling the receiving
  /// dialect asks for.
  static Iterable<String> addressingVariants(
    String path, {
    required PathAddressing addressing,
  }) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return const [];
    if (addressing == PathAddressing.posix) {
      final posix = normalizePosix(trimmed);
      return posix.isEmpty ? const [] : [posix];
    }
    final windows = normalizeWindows(trimmed);
    if (windows.isEmpty) return const [];
    final variants = <String>{
      windows,
      windows.replaceAll(r'\', '/'),
      windowsToMsys(windows) ?? '',
      windowsToWsl(windows) ?? '',
    };
    variants.removeWhere((value) => value.isEmpty);
    return variants;
  }

  /// `C:\Users\me` → `/c/Users/me`; UNC → `//server/share/...`.
  static String? windowsToMsys(String path) {
    final value = path.trim();
    if (value.isEmpty) return null;
    final drive = _drive.firstMatch(value);
    if (drive != null) {
      final letter = drive.group(1)!.toLowerCase();
      final tail = _posixTail(drive.group(2) ?? '');
      return tail.isEmpty ? '/$letter' : '/$letter/$tail';
    }
    final unc = _unc.firstMatch(value);
    if (unc != null) {
      final head = '//${unc.group(1)}/${unc.group(2)}';
      final tail = _posixTail(unc.group(3) ?? '');
      return tail.isEmpty ? head : '$head/$tail';
    }
    return null;
  }

  /// `/c/Users/me` → `C:\Users\me`; `//server/share/...` → UNC.
  static String? msysToWindows(String path) {
    final value = path.trim();
    if (value.isEmpty) return null;
    if (_wsl.hasMatch(value)) return null;
    final drive = _msys.firstMatch(value);
    if (drive != null) {
      final letter = drive.group(1)!.toUpperCase();
      final tail = _windowsTail(drive.group(2) ?? '');
      return tail.isEmpty ? '$letter:\\' : '$letter:\\$tail';
    }
    if (!value.startsWith('//')) return null;
    final segments = value
        .substring(2)
        .split(RegExp(r'[/\\]'))
        .where((segment) => segment.isNotEmpty)
        .toList(growable: false);
    if (segments.length < 2) return null;
    final head = '\\\\${segments[0]}\\${segments[1]}';
    final tail = segments.skip(2).join(r'\');
    return tail.isEmpty ? head : '$head\\$tail';
  }

  /// `C:\Users\me` → `/mnt/c/Users/me`; `\\wsl$\Ubuntu\home` → `/home`.
  static String? windowsToWsl(String path) {
    final value = path.trim();
    if (value.isEmpty) return null;
    final wslUnc = _wslUnc.firstMatch(value.replaceAll('/', r'\'));
    if (wslUnc != null) {
      return '/${wslUnc.group(1)!.replaceAll(r'\', '/')}';
    }
    final drive = _drive.firstMatch(value);
    if (drive != null) {
      final letter = drive.group(1)!.toLowerCase();
      final tail = _posixTail(drive.group(2) ?? '');
      return tail.isEmpty ? '/mnt/$letter' : '/mnt/$letter/$tail';
    }
    return null;
  }

  /// `/mnt/c/Users/me` → `C:\Users\me`.
  static String? wslToWindows(String path) {
    final value = path.trim();
    if (value.isEmpty) return null;
    final drive = _wsl.firstMatch(value);
    if (drive == null) return null;
    final letter = drive.group(1)!.toUpperCase();
    final tail = _windowsTail(drive.group(2) ?? '');
    return tail.isEmpty ? '$letter:\\' : '$letter:\\$tail';
  }

  /// True when [path] is spelled as an absolute Windows path.
  static bool isAbsoluteWindows(String path) {
    final value = path.trim();
    return _drive.hasMatch(value) || _unc.hasMatch(value);
  }

  static String normalizeWindows(String path) =>
      p.windows.normalize(path.trim());

  static String normalizePosix(String path) => p.posix.normalize(path.trim());

  static String _posixTail(String value) => value
      .split(RegExp(r'[/\\]'))
      .where((segment) => segment.isNotEmpty)
      .join('/');

  static String _windowsTail(String value) => value
      .split(RegExp(r'[/\\]'))
      .where((segment) => segment.isNotEmpty)
      .join(r'\');
}
