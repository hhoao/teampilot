import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/git_graph.dart';
import 'package:teampilot/services/git/commit_file_tree_rows.dart';

const _files = [
  GitCommitFileChange('lib/services/b.dart', GitCommitFileStatus.modified),
  GitCommitFileChange('lib/a.dart', GitCommitFileStatus.added),
  GitCommitFileChange('README.md', GitCommitFileStatus.deleted),
  GitCommitFileChange(
    'lib/services/a.dart',
    GitCommitFileStatus.renamed,
    previousPath: 'lib/old_a.dart',
  ),
];

String _label(CommitFileTreeRow row) => switch (row) {
  final CommitFolderTreeRow r => 'folder ${r.path}@${r.depth} (${r.fileCount})',
  final CommitFileTreeFileRow r => 'file ${r.file.path}@${r.depth}',
};

void main() {
  test('flattens each level as sorted folders, then sorted files', () {
    final rows = visibleCommitFileTreeRows(files: _files);
    expect(rows.map(_label).toList(), [
      'folder lib@0 (3)',
      'folder lib/services@1 (2)',
      'file lib/services/a.dart@2',
      'file lib/services/b.dart@2',
      'file lib/a.dart@1',
      'file README.md@0',
    ]);
  });

  test('collapsed folder keeps its row but hides the subtree', () {
    final rows = visibleCommitFileTreeRows(
      files: _files,
      collapsedFolderPaths: {'lib'},
    );
    expect(rows.map(_label).toList(), ['folder lib@0 (3)', 'file README.md@0']);
  });

  test('a nested collapsed folder only hides its own subtree', () {
    final rows = visibleCommitFileTreeRows(
      files: _files,
      collapsedFolderPaths: {'lib/services'},
    );
    expect(rows.map(_label).toList(), [
      'folder lib@0 (3)',
      'folder lib/services@1 (2)',
      'file lib/a.dart@1',
      'file README.md@0',
    ]);
  });

  test('empty commit yields no rows', () {
    expect(visibleCommitFileTreeRows(files: const []), isEmpty);
  });
}
