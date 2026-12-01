import 'package:equatable/equatable.dart';

import 'path_convention.dart';
import 'path_value.dart';

/// The body of a symbolic link: content the OS resolves later.
///
/// A link body is not a path the plan applies to. The apply layer never joins
/// it to `ApplyPlan.workRoot`; the kernel resolves it when something walks
/// through the link, either relative to the directory holding the link or from
/// an absolute root. One `String` cannot say which reading is meant, so the
/// previous sandbox re-guessed it by trying a relative parse and falling back —
/// a guess that only has to be wrong once to write the wrong link. Making the
/// distinction a type moves that decision to construction time, where the
/// producer still knows which it meant.
///
/// Equality follows the value classes it wraps: plan digests are computed over
/// the serialized operations, so two bodies that canonicalise identically must
/// also compare equal here.
sealed class SymlinkTarget extends Equatable {
  const SymlinkTarget();

  /// Parses [spelled] as a link body on [addressing]'s plane.
  ///
  /// Relative is tried first because it is the only reading the plan can
  /// validate completely; an absolute body is accepted as-is and checked for
  /// producer mistakes (UNC, mixed separators) by the apply layer. A string
  /// that is neither reading is rejected here as a producer bug.
  factory SymlinkTarget.parse(
    String spelled, {
    required PathAddressing addressing,
  }) {
    try {
      return RelativeSymlinkTarget(
        RelativePath.parse(spelled, addressing: addressing),
      );
    } on PathFormatException {
      // Not relative; it may still be an absolute path outside the workRoot.
    }
    try {
      return AbsoluteSymlinkTarget(
        RootedPath.inPlane(spelled, addressing: addressing),
      );
    } on PathFormatException {
      throw PathFormatException(
        'Symlink target is neither a relative nor an absolute path: "$spelled"',
      );
    }
  }

  /// The body as it is stored in JSON and handed to the link syscall.
  String get canonical;

  @override
  String toString() => canonical;
}

/// A link body resolved against the directory containing the link — never
/// against the plan's workRoot.
///
/// It is a [RelativePath], so it cannot escape upward: `..` is rejected, which
/// is exactly the set this repo has always accepted for a link body. Allowing
/// an escape would let a plan place a link whose meaning depends on where the
/// workRoot happens to sit, defeating the containment the plan exists to give.
final class RelativeSymlinkTarget extends SymlinkTarget {
  const RelativeSymlinkTarget(this.value);

  final RelativePath value;

  @override
  String get canonical => value.canonical;

  @override
  List<Object?> get props => [value];
}

/// A link body anchored at an absolute path, typically outside the workRoot
/// (a shared resource root). It is the only case the apply layer still has to
/// inspect: the value guarantees it is absolute and dot-free, but not that the
/// producer spelled it for this plane.
final class AbsoluteSymlinkTarget extends SymlinkTarget {
  const AbsoluteSymlinkTarget(this.value);

  final RootedPath value;

  @override
  String get canonical => value.canonical;

  @override
  List<Object?> get props => [value];
}
