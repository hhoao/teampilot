import 'package:equatable/equatable.dart';
import 'package:path/path.dart' as p;

import 'path_convention.dart';

/// A spelled path that cannot be read as a path on the plane it was meant for.
///
/// Separate from `PlanApplyException` on purpose: this fires while a *value* is
/// being constructed (before any I/O), which is a producer bug, not an apply
/// failure. The apply layer converts it into its own error code.
final class PathFormatException implements Exception {
  const PathFormatException(this.message);

  final String message;

  @override
  String toString() => 'PathFormatException: $message';
}

/// A validated relative path: a name sequence with no root and no separator
/// semantics.
///
/// This is deliberately *not* merged with [RootedPath]. A plan's structure is
/// "one absolute root plus operations relative to it", and that structure is
/// only checked at compile time if the two roles are different types. Merging
/// them (as `java.nio.file.Path` does) makes `isAbsolute()` the discriminator,
/// so every misuse has to be caught by a runtime assertion instead.
///
/// Constructing one is where dot segments, drive letters, UNC prefixes and
/// Windows device names are rejected — once, instead of at each use site.
final class RelativePath extends Equatable {
  RelativePath._(this.segments);

  /// Parses [spelled], which must designate something strictly *inside* a root.
  ///
  /// [addressing] is a parse-time fact, not part of the value: it decides
  /// whether `\` is a separator (Windows) or a mixed-separator producer bug
  /// (POSIX), and whether Windows device names have to be rejected.
  factory RelativePath.parse(
    String spelled, {
    required PathAddressing addressing,
  }) {
    if (spelled.isEmpty) {
      throw const PathFormatException('Relative path is empty');
    }
    if (spelled.contains('\x00')) {
      throw const PathFormatException('Relative path contains NUL');
    }
    final context = _Plane.context(addressing);
    if (context.isAbsolute(spelled) || _deviceRoot.hasMatch(spelled)) {
      throw PathFormatException('Relative path must not be rooted: $spelled');
    }
    if (_driveRelative.hasMatch(spelled)) {
      // `C:x` is relative to the drive's current directory, which does not
      // exist for us. On a POSIX plane a colon is a legal filename character,
      // but a single-letter drive prefix in a plan path can only come from a
      // producer that spelled it for Windows, so both planes reject it.
      throw PathFormatException('Drive-relative path is not allowed: $spelled');
    }
    if (addressing == PathAddressing.posix && spelled.contains(r'\')) {
      // On a POSIX plane a backslash is a legal filename character, so this can
      // only be a producer that spelled the path for Windows. Failing loudly is
      // better than creating a file whose name contains a backslash.
      throw PathFormatException(
        'Relative path mixes separators on a POSIX plane: $spelled',
      );
    }
    final segments = addressing == PathAddressing.windows
        ? spelled.split(_windowsSeparators)
        : spelled.split('/');
    for (final segment in segments) {
      if (segment.isEmpty) {
        throw PathFormatException(
          'Relative path has an empty segment: $spelled',
        );
      }
      if (segment == '.' || segment == '..') {
        throw PathFormatException('Relative path has a dot segment: $spelled');
      }
    }
    if (addressing == PathAddressing.windows &&
        segments.any(_windowsDeviceSegment.hasMatch)) {
      throw PathFormatException(
        'Relative path names a Windows device: $spelled',
      );
    }
    return RelativePath._(List.unmodifiable(segments));
  }

  /// The name sequence, outermost first. Never empty.
  final List<String> segments;

  /// Neutral spelling: always `/`-joined.
  ///
  /// A relative path has no addressing, so it has no separator of its own; the
  /// root that consumes it supplies one. This form exists for JSON and for
  /// operation ids, both of which must be stable across planes.
  String get canonical => segments.join('/');

  /// The immediate parent, or `null` for a single-segment path.
  RelativePath? get parent => segments.length <= 1
      ? null
      : RelativePath._(
          List.unmodifiable(segments.sublist(0, segments.length - 1)),
        );

  /// Appends [name] as one more segment.
  ///
  /// [name] is a single component: a separator or a dot segment inside it is a
  /// caller bug, not something to split.
  RelativePath child(String name) {
    if (name.isEmpty || name == '.' || name == '..') {
      throw PathFormatException('Invalid path segment: $name');
    }
    if (name.contains('/') || name.contains(r'\') || name.contains('\x00')) {
      throw PathFormatException('Path segment contains a separator: $name');
    }
    return RelativePath._(List.unmodifiable([...segments, name]));
  }

  @override
  List<Object?> get props => [segments];

  @override
  String toString() => canonical;
}

/// An absolute path bound to the addressing of the plane that owns it.
///
/// The value knows *which plane* it addresses (unlike a `String`) and stores its
/// names structurally (root + segments), so containment, parent and relative
/// computation are one implementation instead of three string comparisons that
/// each remember case folding and separator rules slightly differently.
///
/// It deliberately carries no dialect: `C:\Users\me`, `/c/Users/me` and
/// `/mnt/c/Users/me` are the same value. A dialect appears only when the value
/// is [render]ed for a process, which is the one place where the fact "bash
/// wants `/c/`" belongs.
final class RootedPath extends Equatable {
  RootedPath._({
    required this.addressing,
    required this.root,
    required this.segments,
  });

  /// Parses [spelled] written by a [dialect] process addressing [addressing].
  factory RootedPath.parse(
    String spelled, {
    required PathAddressing addressing,
    required PathDialect dialect,
  }) => RootedPath.inPlane(
    PathProjection.resolve(spelled, dialect: dialect, addressing: addressing),
    addressing: addressing,
  );

  /// Parses [spelled] in the spelling the owning plane uses.
  ///
  /// This is the entry point for JSON and for values that never left the plane.
  factory RootedPath.inPlane(
    String spelled, {
    required PathAddressing addressing,
  }) {
    if (spelled.isEmpty) {
      throw const PathFormatException('Rooted path is empty');
    }
    if (spelled.contains('\x00')) {
      throw const PathFormatException('Rooted path contains NUL');
    }
    if (_deviceRoot.hasMatch(spelled)) {
      throw PathFormatException('Device paths are not supported: $spelled');
    }
    final context = _Plane.context(addressing);
    if (!context.isAbsolute(spelled)) {
      throw PathFormatException('Rooted path must be absolute: $spelled');
    }
    final normalized = context.normalize(spelled);
    final root = context.rootPrefix(normalized);
    if (root.isEmpty) {
      throw PathFormatException('Rooted path has no root: $spelled');
    }
    final rest = normalized.substring(root.length);
    final segments = rest.isEmpty
        ? const <String>[]
        : List<String>.unmodifiable(
            rest
                .split(_Plane.separator(addressing))
                .where((segment) => segment.isNotEmpty),
          );
    if (segments.any((segment) => segment == '.' || segment == '..')) {
      throw PathFormatException('Rooted path escapes its root: $spelled');
    }
    return RootedPath._(addressing: addressing, root: root, segments: segments);
  }

  final PathAddressing addressing;

  /// `C:\`, `\\server\share`, or `/` — the part a path cannot climb above.
  final String root;

  /// Names below [root], outermost first. Empty means the root itself.
  final List<String> segments;

  bool get isRoot => segments.isEmpty;

  /// Spelling in the owning plane's convention: `C:\Users\me`, `/home/u`.
  String get canonical {
    final separator = _Plane.separator(addressing);
    if (segments.isEmpty) return root;
    final tail = segments.join(separator);
    return root.endsWith(separator) ? '$root$tail' : '$root$separator$tail';
  }

  /// Spelling a [dialect] process expects. The only way a path becomes argv,
  /// an environment value, or config text.
  String render(PathDialect dialect) =>
      PathProjection.spell(canonical, addressing: addressing, dialect: dialect);

  /// [relative] resolved against this path.
  RootedPath child(RelativePath relative) => RootedPath._(
    addressing: addressing,
    root: root,
    segments: List.unmodifiable([...segments, ...relative.segments]),
  );

  RootedPath? get parent => segments.isEmpty
      ? null
      : RootedPath._(
          addressing: addressing,
          root: root,
          segments: List.unmodifiable(segments.sublist(0, segments.length - 1)),
        );

  /// True when [other] is this path or lives below it.
  ///
  /// Comparison folds case on Windows and compares segment by segment, so
  /// `C:\ab` does not "contain" `C:\a\b` the way a string prefix test would.
  bool contains(RootedPath other) {
    if (other.addressing != addressing || !_sameRoot(other)) return false;
    if (other.segments.length < segments.length) return false;
    for (var index = 0; index < segments.length; index++) {
      if (_fold(segments[index]) != _fold(other.segments[index])) return false;
    }
    return true;
  }

  /// This path expressed below [other], or `null` when [other] is not an
  /// ancestor (or is this path itself — there is no relative path from a root
  /// to itself).
  RelativePath? relativeTo(RootedPath other) {
    if (!other.contains(this) || other.segments.length == segments.length) {
      return null;
    }
    return RelativePath._(
      List.unmodifiable(segments.skip(other.segments.length)),
    );
  }

  bool _sameRoot(RootedPath other) => _fold(root) == _fold(other.root);

  String _fold(String value) =>
      addressing == PathAddressing.windows ? value.toLowerCase() : value;

  @override
  List<Object?> get props => [
    addressing,
    _fold(root),
    segments.map(_fold).toList(growable: false),
  ];

  @override
  String toString() => canonical;
}

abstract final class _Plane {
  static p.Context context(PathAddressing addressing) =>
      addressing == PathAddressing.windows ? p.windows : p.posix;

  static String separator(PathAddressing addressing) =>
      addressing == PathAddressing.windows ? r'\' : '/';
}

final RegExp _windowsSeparators = RegExp(r'[\\/]');
final RegExp _driveRelative = RegExp(r'^[A-Za-z]:');
final RegExp _deviceRoot = RegExp(r'^\\\\[.?.]\\');
final RegExp _windowsDeviceSegment = RegExp(
  r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)',
  caseSensitive: false,
);
