import 'package:path/path.dart' as p;

/// POSIX path context for roots that are already POSIX (`/…`, `\\…`, `//…`).
p.Context get posixPathContext => p.Context(style: p.Style.posix);

/// Path context implied by the shape of [root].
///
/// A remote (POSIX) data root keeps POSIX separators even when the process
/// itself runs on Windows.
p.Context pathContextForDataRoot(String root) {
  final trimmed = root.trim();
  if (trimmed.startsWith('/') ||
      trimmed.startsWith(r'\\') ||
      trimmed.startsWith('//')) {
    return posixPathContext;
  }
  return p.context;
}
