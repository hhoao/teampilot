import 'package:path/path.dart' as p;

import '../../models/git_graph.dart';

/// One flattened row of a commit's changed-file tree: a folder or a file.
sealed class CommitFileTreeRow {
  const CommitFileTreeRow({required this.depth});

  /// Nesting level; 0 = repository root.
  final int depth;
}

class CommitFolderTreeRow extends CommitFileTreeRow {
  const CommitFolderTreeRow({
    required this.path,
    required this.name,
    required this.fileCount,
    required super.depth,
  });

  /// Folder path relative to the repository root.
  final String path;
  final String name;

  /// Number of files below this folder (recursive).
  final int fileCount;
}

class CommitFileTreeFileRow extends CommitFileTreeRow {
  const CommitFileTreeFileRow({required this.file, required super.depth});

  final GitCommitFileChange file;
}

/// Flattens a commit's changed files into folder + file rows for tree view.
///
/// Collapse state is the set of *collapsed* folders, so the default is fully
/// expanded and a stale path left over from a previously selected commit
/// simply never matches. Folders and files are sorted by name at each level.
List<CommitFileTreeRow> visibleCommitFileTreeRows({
  required List<GitCommitFileChange> files,
  Set<String> collapsedFolderPaths = const {},
}) {
  if (files.isEmpty) return const [];

  final root = _FolderNode();
  for (final file in files) {
    final segments = p.posix.split(p.posix.normalize(file.path));
    var node = root;
    for (var i = 0; i < segments.length - 1; i++) {
      node = node.folders.putIfAbsent(segments[i], _FolderNode.new);
    }
    node.files.add(file);
  }

  final rows = <CommitFileTreeRow>[];

  void walk(_FolderNode node, String folderPath, int depth) {
    final folderNames = node.folders.keys.toList()..sort();
    for (final name in folderNames) {
      final child = node.folders[name]!;
      final childPath = folderPath.isEmpty
          ? name
          : p.posix.join(folderPath, name);
      rows.add(
        CommitFolderTreeRow(
          path: childPath,
          name: name,
          fileCount: child.totalFiles,
          depth: depth,
        ),
      );
      if (!collapsedFolderPaths.contains(childPath)) {
        walk(child, childPath, depth + 1);
      }
    }
    final sortedFiles = node.files.toList()
      ..sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
    for (final file in sortedFiles) {
      rows.add(CommitFileTreeFileRow(file: file, depth: depth));
    }
  }

  walk(root, '', 0);
  return rows;
}

class _FolderNode {
  final Map<String, _FolderNode> folders = {};
  final List<GitCommitFileChange> files = [];

  int get totalFiles =>
      files.length +
      folders.values.fold(0, (sum, folder) => sum + folder.totalFiles);
}
