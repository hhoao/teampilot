import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/models/git_status.dart';
import 'package:teampilot/services/git/git_changes_visible_rows.dart';

GitFileChange change(
  String path, {
  bool staged = false,
  GitChangeKind kind = GitChangeKind.modified,
}) => GitFileChange(path: path, kind: kind, staged: staged);

void main() {
  test('sections keep staged and unstaged rows separate', () {
    final sections = visibleGitChangesSections(
      staged: [change('a.txt', staged: true)],
      unstaged: [change('a.txt'), change('b.txt')],
      expandedFolderPaths: const {},
    );
    expect(sections.staged.rows.map((r) => r.change!.path), ['a.txt']);
    expect(sections.changes.rows.map((r) => r.change!.path), [
      'a.txt',
      'b.txt',
    ]);
    expect(sections.staged.allSelected, isTrue);
    expect(sections.changes.noneSelected, isTrue);
  });

  test('untracked files split into the unversioned section', () {
    final sections = visibleGitChangesSections(
      staged: const [],
      unstaged: [
        change('tracked.dart'),
        change('new.ts', kind: GitChangeKind.untracked),
      ],
      expandedFolderPaths: const {},
    );
    expect(sections.changes.rows.map((r) => r.change!.path), ['tracked.dart']);
    expect(sections.unversioned.rows.map((r) => r.change!.path), ['new.ts']);
    expect(sections.changes.totalCount, 1);
    expect(sections.unversioned.totalCount, 1);
  });

  test('checkbox state is the real index flag, not a projection', () {
    final sections = visibleGitChangesSections(
      staged: [change('b.txt', staged: true)],
      unstaged: [change('a.txt'), change('b.txt')],
      expandedFolderPaths: const {},
    );
    final stagedB = sections.staged.rows.single.change!;
    final changesB = sections.changes.rows
        .firstWhere((r) => r.change!.path == 'b.txt')
        .change!;
    final changesA = sections.changes.rows
        .firstWhere((r) => r.change!.path == 'a.txt')
        .change!;
    expect(stagedB.staged, isTrue);
    expect(changesB.staged, isFalse);
    expect(changesA.staged, isFalse);
  });

  test('folder tri-state counts come from the real index flag', () {
    final sections = visibleGitChangesSections(
      staged: [
        change('domain/Foo.java', staged: true),
        change('domain/core/Bar.java', staged: true),
      ],
      unstaged: [change('domain/Foo.java'), change('domain/core/Bar.java')],
      expandedFolderPaths: const {'domain', 'domain/core'},
    );
    final stagedFolders = sections.staged.rows.where((r) => r.isFolder);
    expect(
      stagedFolders.every((r) => r.subtreeSelectedCount == r.subtreeTotalCount),
      isTrue,
    );
    final changesFolders = sections.changes.rows.where((r) => r.isFolder);
    expect(changesFolders.every((r) => r.subtreeSelectedCount == 0), isTrue);
  });

  test(
    'min content width accounts for checkbox + status column per row type',
    () {
      const style = TextStyle(fontSize: 12);
      final file = GitChangesVisibleRow.file(change: change('aaaaa'), depth: 0);
      final folder = GitChangesVisibleRow.folder(
        folderPath: 'aaaaa',
        name: 'aaaaa',
        depth: 0,
        subtreeSelectedCount: 0,
        subtreeTotalCount: 1,
      );
      final wFile = gitChangesMinContentWidth(
        rows: [file],
        fileLabelStyle: style,
        folderLabelStyle: style,
      );
      final wFolder = gitChangesMinContentWidth(
        rows: [folder],
        fileLabelStyle: style,
        folderLabelStyle: style,
      );
      expect(wFile - wFolder, closeTo(kGitChangesTrailingColumnWidth, 1));
      expect(wFile, greaterThan(100));
    },
  );

  test('files within a folder are ordered by basename', () {
    final sections = visibleGitChangesSections(
      staged: [change('b.java', staged: true)],
      unstaged: [change('a.dart'), change('c.txt')],
      expandedFolderPaths: const {},
    );
    final files = sections.changes.rows
        .where((r) => !r.isFolder)
        .map((r) => p.basename(r.change!.path))
        .toList();
    expect(files, ['a.dart', 'c.txt']);
  });
}
