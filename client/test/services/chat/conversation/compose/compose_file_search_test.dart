import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_file_search.dart';
import 'package:teampilot/services/file_tree/workspace_file_search.dart';

import '../../../../support/in_memory_filesystem.dart';

void main() {
  group('searchComposeFiles', () {
    late InMemoryFilesystem fs;
    const root = '/workspace';

    setUp(() async {
      fs = InMemoryFilesystem();
      await fs.writeString('$root/main.dart', '');
      await fs.writeString('$root/readme.md', '');
      await fs.writeString('$root/lib/widget.dart', '');
      await fs.writeString('$root/lib/main_page.dart', '');
      await fs.writeString('$root/lib/src/deep.dart', '');
    });

    Future<List<String>> search(String query) async {
      final candidates = await searchComposeFiles(
        fs: fs,
        workspaceRoot: root,
        query: query,
        usesPosixPaths: true,
      );
      return [for (final candidate in candidates) candidate.relativePath];
    }

    test('an empty query lists the root entries, directories first', () async {
      expect(await search(''), ['lib/', 'main.dart', 'readme.md']);
    });

    test('a trailing slash lists that directory, not name matches', () async {
      expect(await search('lib/'), [
        'lib/src/',
        'lib/main_page.dart',
        'lib/widget.dart',
      ]);
    });

    test('a path query filters inside that directory by prefix', () async {
      expect(await search('lib/ma'), ['lib/main_page.dart']);
    });
  });

  group('mergeComposeCandidates', () {
    test('dirs first (with trailing slash), then files, each alphabetical', () {
      final candidates = mergeComposeCandidates(
        directoryPaths: const ['src/utils', 'src'],
        fileMatches: const [
          WorkspaceFileMatch(
            path: '/ws/src/main.dart',
            name: 'main.dart',
            relativePath: 'src/main.dart',
          ),
          WorkspaceFileMatch(
            path: '/ws/readme.md',
            name: 'readme.md',
            relativePath: 'readme.md',
          ),
        ],
      );

      expect(candidates, hasLength(4));
      expect(candidates[0].isDirectory, isTrue);
      expect(candidates[0].relativePath, 'src/');
      expect(candidates[1].isDirectory, isTrue);
      expect(candidates[1].relativePath, 'src/utils/');
      expect(candidates[2].isDirectory, isFalse);
      expect(candidates[2].relativePath, 'readme.md');
      expect(candidates[3].isDirectory, isFalse);
      expect(candidates[3].relativePath, 'src/main.dart');
    });

    test('insert text keeps the trailing slash for directories', () {
      final candidates = mergeComposeCandidates(
        directoryPaths: const ['lib'],
        fileMatches: const [
          WorkspaceFileMatch(
            path: '/ws/lib/app.dart',
            name: 'app.dart',
            relativePath: 'lib/app.dart',
          ),
        ],
      );
      expect(candidates.first.insertText, '@lib/');
      expect(candidates.last.insertText, '@lib/app.dart');
    });
  });
}
