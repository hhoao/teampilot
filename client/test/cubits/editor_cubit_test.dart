import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/editor_cubit.dart';
import 'package:teampilot/models/diff_identity.dart';
import 'package:teampilot/services/diff/diff_engine.dart';
import 'package:teampilot/services/editor/editor_messages.dart';
import 'package:teampilot/services/editor/file_editor_theme.dart';
import 'package:teampilot/services/io/filesystem.dart';
import 'package:teampilot/services/io/local_filesystem.dart';

import '../services/editor_platform/fake_ts_worker.dart';
import '../support/in_memory_filesystem.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ws = 'ws-test';

  test('openFile loads text and marks dirty after edit', () async {
    final dir = await Directory.systemTemp.createTemp('teampilot_editor_');
    final file = File('${dir.path}/sample.txt');
    await file.writeAsString('hello');

    final cubit = EditorCubit(
      fs: LocalFilesystem(),
      storage: fakeHomeStorage(),
    );
    addTearDown(cubit.close);

    await cubit.openFile(ws, file.path);
    expect(cubit.state.bucket(ws).hasOpenFiles, isTrue);
    expect(cubit.state.bucket(ws).openFilePaths, [file.path]);
    expect(cubit.controllerFor(ws, file.path)?.text, 'hello');

    cubit.controllerFor(ws, file.path)!.text = 'hello world';
    await Future<void>.delayed(Duration.zero);
    expect(cubit.state.bucket(ws).isDirty(file.path), isTrue);

    final saved = await cubit.saveFile(ws, file.path);
    expect(saved, isTrue);
    expect(cubit.state.bucket(ws).isDirty(file.path), isFalse);
    expect(await file.readAsString(), 'hello world');

    cubit.controllerFor(ws, file.path)!.text = 'changed again';
    await Future<void>.delayed(Duration.zero);
    expect(cubit.state.bucket(ws).isDirty(file.path), isTrue);

    cubit.revertFile(ws, file.path);
    expect(cubit.state.bucket(ws).isDirty(file.path), isFalse);
    expect(cubit.controllerFor(ws, file.path)?.text, 'hello world');

    await dir.delete(recursive: true);
  });

  test('editorKeyFor is a stable, per-file GlobalKey', () async {
    final dir = await Directory.systemTemp.createTemp('teampilot_editor_key_');
    addTearDown(() => dir.delete(recursive: true));
    final a = File('${dir.path}/a.txt')..writeAsStringSync('a');
    final b = File('${dir.path}/b.txt')..writeAsStringSync('b');

    final cubit = EditorCubit(
      fs: LocalFilesystem(),
      storage: fakeHomeStorage(),
    );
    addTearDown(cubit.close);

    await cubit.openFile(ws, a.path);
    await cubit.openFile(ws, b.path);

    final keyA = cubit.editorKeyFor(ws, a.path);
    final keyB = cubit.editorKeyFor(ws, b.path);

    expect(keyA, isA<GlobalKey>());
    expect(keyB, isA<GlobalKey>());
    expect(identical(cubit.editorKeyFor(ws, a.path), keyA), isTrue);
    expect(identical(keyA, keyB), isFalse);

    cubit.closeFile(ws, a.path, force: true);
    expect(cubit.editorKeyFor(ws, a.path), isNull);
    await cubit.openFile(ws, a.path);
    expect(identical(cubit.editorKeyFor(ws, a.path), keyA), isFalse);
  });

  test(
    'openDiff keeps staged and unstaged separate; close leaves file',
    () async {
      final cubit = EditorCubit(
        fs: LocalFilesystem(),
        storage: fakeHomeStorage(),
      );
      addTearDown(cubit.close);

      cubit.openDiff(
        workspaceId: ws,
        identity: const ScmDiffIdentity('/repo/a.dart', ScmDiffMode.unstaged),
        title: 'a.dart',
        diffText: 'diff --git a',
      );
      cubit.openDiff(
        workspaceId: ws,
        identity: const ScmDiffIdentity('/repo/a.dart', ScmDiffMode.staged),
        title: 'a.dart',
        diffText: 'diff --git b',
      );

      final bucket = cubit.state.bucket(ws);
      expect(bucket.openDiffs.length, 2);
      expect(
        bucket
            .openDiffs[const ScmDiffIdentity(
              '/repo/a.dart',
              ScmDiffMode.unstaged,
            ).storageKey]
            ?.diffText,
        'diff --git a',
      );

      final dir = await Directory.systemTemp.createTemp(
        'teampilot_editor_diff_',
      );
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/a.dart')..writeAsStringSync('x');
      await cubit.openFile(ws, file.path);

      cubit.closeDiff(
        ws,
        const ScmDiffIdentity('/repo/a.dart', ScmDiffMode.unstaged).storageKey,
      );
      expect(cubit.state.bucket(ws).openDiffs.length, 1);
      expect(cubit.state.bucket(ws).openFilePaths, [file.path]);
    },
  );

  test('file buckets are isolated per workspace', () async {
    final dir = await Directory.systemTemp.createTemp('teampilot_editor_ws_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/a.txt')..writeAsStringSync('hi');

    final cubit = EditorCubit(
      fs: LocalFilesystem(),
      storage: fakeHomeStorage(),
    );
    addTearDown(cubit.close);

    await cubit.openFile('ws-a', file.path);
    expect(cubit.state.bucket('ws-a').openFilePaths, [file.path]);
    expect(cubit.state.bucket('ws-b').openFilePaths, isEmpty);
  });

  test(
    'wires a DocumentSession + token provider for a highlightable file',
    () async {
      final dir = await Directory.systemTemp.createTemp('teampilot_editor_ts_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/a.json')
        ..writeAsStringSync('{"hello": "world"}');

      final pool = FakeTsWorkerPool();
      final cubit = EditorCubit(
        fs: LocalFilesystem(),
        storage: fakeHomeStorage(),
        workerPool: pool,
      );
      addTearDown(cubit.close);

      await cubit.openFile(ws, file.path);

      // JSON resolves to the json pack, so a worker session is opened and the
      // viewport is colored before the file reports "open".
      expect(cubit.documentSessionFor(ws, file.path), isNotNull);
      expect(pool.handles, hasLength(1));
      final provider = cubit.tokenProviderFor(ws, file.path);
      expect(provider, isNotNull);
      expect(provider!.tokensForLine(0), isNotEmpty);
    },
  );

  test(
    'plain-text file opens with no worker session or token provider',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'teampilot_editor_txt_',
      );
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/notes.txt')..writeAsStringSync('hello');

      final pool = FakeTsWorkerPool();
      final cubit = EditorCubit(
        fs: LocalFilesystem(),
        storage: fakeHomeStorage(),
        workerPool: pool,
      );
      addTearDown(cubit.close);

      await cubit.openFile(ws, file.path);

      // A session object exists but the file is plain text: no worker attach.
      expect(pool.handles, isEmpty);
      expect(cubit.tokenProviderFor(ws, file.path)!.tokensForLine(0), isEmpty);
    },
  );

  test('editing forwards an incremental edit to the session', () async {
    final dir = await Directory.systemTemp.createTemp('teampilot_editor_edit_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/a.json')..writeAsStringSync('{"a": "b"}');

    final pool = FakeTsWorkerPool();
    final cubit = EditorCubit(
      fs: LocalFilesystem(),
      storage: fakeHomeStorage(),
      workerPool: pool,
    );
    addTearDown(cubit.close);

    await cubit.openFile(ws, file.path);
    final queriesAfterOpen = pool.queryCount;

    // Insert before the closing quote of the value: {"a": "b"} -> {"a": "bX"}.
    cubit.controllerFor(ws, file.path)!.text = '{"a": "bX"}';
    await pumpEventQueue();

    // applyEdit enqueues a re-tokenization query for the edited/viewport lines.
    expect(pool.queryCount, greaterThan(queriesAfterOpen));
    expect(cubit.state.bucket(ws).isDirty(file.path), isTrue);
  });

  test('closeFile disposes the DocumentSession worker attachment', () async {
    final dir = await Directory.systemTemp.createTemp(
      'teampilot_editor_close_',
    );
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/a.json')..writeAsStringSync('{"a": "b"}');

    final pool = FakeTsWorkerPool();
    final cubit = EditorCubit(
      fs: LocalFilesystem(),
      storage: fakeHomeStorage(),
      workerPool: pool,
    );
    addTearDown(cubit.close);

    await cubit.openFile(ws, file.path);
    final handle = pool.handles.single;
    expect(handle.isClosed, isFalse);

    cubit.closeFile(ws, file.path, force: true);

    expect(cubit.documentSessionFor(ws, file.path), isNull);
    expect(cubit.tokenProviderFor(ws, file.path), isNull);
    expect(handle.isClosed, isTrue);
    expect(handle.disposeSent, isTrue);
  });

  test(
    'closeFile cancels in-flight open so late read does not reopen',
    () async {
      final gate = Completer<void>();
      final fs = _GatedFilesystem(gate);
      fs.files['/repo/a.txt'] = 'hello';

      final cubit = EditorCubit(fs: fs, storage: fakeHomeStorage());
      addTearDown(cubit.close);

      final pending = cubit.openFile(ws, '/repo/a.txt');
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.bucket(ws).loadingPaths, contains('/repo/a.txt'));

      expect(cubit.closeFile(ws, '/repo/a.txt', force: true), isTrue);
      expect(cubit.state.bucket(ws).loadingPaths, isEmpty);

      gate.complete();
      await pending;
      expect(cubit.state.bucket(ws).openFilePaths, isEmpty);
      expect(cubit.controllerFor(ws, '/repo/a.txt'), isNull);
    },
  );

  test(
    'closeFile cancels in-flight image open so late read does not keep bytes',
    () async {
      final gate = Completer<void>();
      final fs = _GatedFilesystem(gate);
      fs.byteFiles['/repo/dot.png'] = <int>[
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
      ];

      final cubit = EditorCubit(fs: fs, storage: fakeHomeStorage());
      addTearDown(cubit.close);

      final pending = cubit.openFile(ws, '/repo/dot.png');
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.bucket(ws).loadingPaths, contains('/repo/dot.png'));

      expect(cubit.closeFile(ws, '/repo/dot.png', force: true), isTrue);
      expect(cubit.state.bucket(ws).loadingPaths, isEmpty);

      gate.complete();
      await pending;
      expect(cubit.state.bucket(ws).openFilePaths, isEmpty);
      expect(cubit.bytesFor(ws, '/repo/dot.png'), isNull);
    },
  );

  test('openFile loads image bytes without text controller', () async {
    final fs = InMemoryFilesystem();
    fs.byteFiles['/repo/dot.png'] = <int>[
      0x89,
      0x50,
      0x4E,
      0x47,
      0x0D,
      0x0A,
      0x1A,
      0x0A,
    ];
    final cubit = EditorCubit(fs: fs, storage: fakeHomeStorage());
    addTearDown(cubit.close);

    await cubit.openFile(ws, '/repo/dot.png');
    expect(cubit.state.bucket(ws).openFilePaths, ['/repo/dot.png']);
    expect(cubit.controllerFor(ws, '/repo/dot.png'), isNull);
    expect(cubit.bytesFor(ws, '/repo/dot.png'), isNotNull);
    expect(cubit.documentSessionFor(ws, '/repo/dot.png'), isNull);

    cubit.closeFile(ws, '/repo/dot.png', force: true);
    expect(cubit.bytesFor(ws, '/repo/dot.png'), isNull);
  });

  group('writable unstaged diff', () {
    const path = '/repo/a.txt';
    const identity = ScmDiffIdentity(path, ScmDiffMode.unstaged);
    final diffKey = identity.storageKey;

    Future<EditorCubit> cubitWithDiff({
      required InMemoryFilesystem fs,
      required String left,
      required String right,
      DiffReload? reloadDiff,
    }) async {
      fs.files[path] = right;
      final cubit = EditorCubit(fs: fs, storage: fakeHomeStorage());
      addTearDown(cubit.close);
      cubit.openDiff(
        workspaceId: ws,
        identity: identity,
        title: 'a.txt',
        diffText: 'initial',
        reloadDiff: reloadDiff,
      );
      await cubit.bindWritableDiff(
        workspaceId: ws,
        diffKey: diffKey,
        absolutePath: path,
        lastLoadedCanonical: right,
      );
      return cubit;
    }

    test('bind and updateDiffCanonical marks diff dirty', () async {
      final fs = InMemoryFilesystem();
      final cubit = await cubitWithDiff(
        fs: fs,
        left: 'a\nb\nc',
        right: 'a\nx\nc',
      );

      expect(cubit.isDiffWritable(diffKey), isTrue);
      expect(cubit.isDiffDirty(diffKey), isFalse);
      expect(cubit.diffCanonicalFor(diffKey), 'a\nx\nc');

      cubit.updateDiffCanonical(diffKey, 'a\ny\nc');
      expect(cubit.isDiffDirty(diffKey), isTrue);
      expect(cubit.state.bucket(ws).dirtyDiffKeys, contains(diffKey));
      expect(cubit.diffCanonicalFor(diffKey), 'a\ny\nc');
    });

    test('openDiff stores onWorkingTreeWritten; apply invokes it', () async {
      final fs = InMemoryFilesystem();
      const left = 'a\nb\nc';
      const right = 'a\nx\nc';
      fs.files[path] = right;
      var refreshCount = 0;
      final cubit = EditorCubit(fs: fs, storage: fakeHomeStorage());
      addTearDown(cubit.close);
      cubit.openDiff(
        workspaceId: ws,
        identity: identity,
        title: 'a.txt',
        diffText: 'initial',
        onWorkingTreeWritten: () async {
          refreshCount++;
        },
      );
      await cubit.bindWritableDiff(
        workspaceId: ws,
        diffKey: diffKey,
        absolutePath: path,
        lastLoadedCanonical: right,
      );
      final result = computeLineDiff(left, right);
      final block = result.blocks.single;

      final applied = await cubit.applyDiffHunk(
        workspaceId: ws,
        diffKey: diffKey,
        result: result,
        block: block,
        discardDirtyIfNeeded: false,
      );

      expect(applied, isTrue);
      expect(refreshCount, 1);
    });

    test('applyDiffHunk on clean diff writes and reloads', () async {
      final fs = InMemoryFilesystem();
      const left = 'a\nb\nc';
      const right = 'a\nx\nc';
      var reloadCount = 0;
      final cubit = await cubitWithDiff(
        fs: fs,
        left: left,
        right: right,
        reloadDiff: (_, __) async {
          reloadCount++;
          return 'reloaded diff';
        },
      );
      final result = computeLineDiff(left, right);
      final block = result.blocks.single;

      final applied = await cubit.applyDiffHunk(
        workspaceId: ws,
        diffKey: diffKey,
        result: result,
        block: block,
        discardDirtyIfNeeded: false,
      );

      expect(applied, isTrue);
      expect(fs.files[path], left);
      expect(cubit.isDiffDirty(diffKey), isFalse);
      expect(cubit.diffCanonicalFor(diffKey), left);
      expect(reloadCount, 1);
      expect(
        cubit.state.bucket(ws).openDiffs[diffKey]?.diffText,
        'reloaded diff',
      );
    });

    test('applyDiffHunk fails when dirty without discard', () async {
      final fs = InMemoryFilesystem();
      const left = 'a\nb\nc';
      const right = 'a\nx\nc';
      final cubit = await cubitWithDiff(fs: fs, left: left, right: right);
      final result = computeLineDiff(left, right);
      final block = result.blocks.single;

      cubit.updateDiffCanonical(diffKey, 'a\ny\nc');
      final applied = await cubit.applyDiffHunk(
        workspaceId: ws,
        diffKey: diffKey,
        result: result,
        block: block,
        discardDirtyIfNeeded: false,
      );

      expect(applied, isFalse);
      expect(fs.files[path], right);
      expect(cubit.isDiffDirty(diffKey), isTrue);
    });

    test('applyDiffHunk with discard restores then applies', () async {
      final fs = InMemoryFilesystem();
      const left = 'a\nb\nc';
      const right = 'a\nx\nc';
      final cubit = await cubitWithDiff(fs: fs, left: left, right: right);
      final result = computeLineDiff(left, right);
      final block = result.blocks.single;

      cubit.updateDiffCanonical(diffKey, 'a\ny\nc');
      final applied = await cubit.applyDiffHunk(
        workspaceId: ws,
        diffKey: diffKey,
        result: result,
        block: block,
        discardDirtyIfNeeded: true,
      );

      expect(applied, isTrue);
      expect(fs.files[path], left);
      expect(cubit.isDiffDirty(diffKey), isFalse);
      expect(cubit.diffCanonicalFor(diffKey), left);
    });

    test(
      'apply with discard restores canonical before write even when write fails',
      () async {
        final fs = _FailingWriteFilesystem();
        const left = 'a\nb\nc';
        const right = 'a\nx\nc';
        final cubit = await cubitWithDiff(fs: fs, left: left, right: right);
        final result = computeLineDiff(left, right);
        final block = result.blocks.single;

        cubit.updateDiffCanonical(diffKey, 'a\ny\nc');
        final applied = await cubit.applyDiffHunk(
          workspaceId: ws,
          diffKey: diffKey,
          result: result,
          block: block,
          discardDirtyIfNeeded: true,
        );

        expect(applied, isFalse);
        expect(fs.files[path], right);
        expect(cubit.isDiffDirty(diffKey), isFalse);
        expect(cubit.diffCanonicalFor(diffKey), right);
        expect(cubit.state.bucket(ws).dirtyDiffKeys, isNot(contains(diffKey)));
        expect(cubit.state.snackbarMessage, startsWith('diffApplyFailed:'));
      },
    );

    test('saveDiffWorkingTree writes dirty canonical', () async {
      final fs = InMemoryFilesystem();
      const right = 'a\nx\nc';
      var reloadCount = 0;
      final cubit = await cubitWithDiff(
        fs: fs,
        left: 'a\nb\nc',
        right: right,
        reloadDiff: (_, __) async {
          reloadCount++;
          return 'saved reload';
        },
      );

      cubit.updateDiffCanonical(diffKey, 'a\nsaved\nc');
      final saved = await cubit.saveDiffWorkingTree(ws, diffKey);

      expect(saved, isTrue);
      expect(fs.files[path], 'a\nsaved\nc');
      expect(cubit.isDiffDirty(diffKey), isFalse);
      expect(reloadCount, 1);
      expect(
        cubit.state.bucket(ws).openDiffs[diffKey]?.diffText,
        'saved reload',
      );
    });

    test(
      'saveDiffWorkingTree write failure preserves dirty canonical',
      () async {
        final fs = _FailingWriteFilesystem();
        const right = 'a\nx\nc';
        final cubit = await cubitWithDiff(
          fs: fs,
          left: 'a\nb\nc',
          right: right,
        );

        cubit.updateDiffCanonical(diffKey, 'a\nsaved\nc');
        final saved = await cubit.saveDiffWorkingTree(ws, diffKey);

        expect(saved, isFalse);
        expect(fs.files[path], right);
        expect(cubit.isDiffDirty(diffKey), isTrue);
        expect(cubit.diffCanonicalFor(diffKey), 'a\nsaved\nc');
        expect(cubit.state.snackbarMessage, startsWith('diffSaveFailed:'));
      },
    );

    test('retryDiffReload after failed reload succeeds', () async {
      final fs = InMemoryFilesystem();
      const left = 'a\nb\nc';
      const right = 'a\nx\nc';
      var reloadAttempts = 0;
      final cubit = await cubitWithDiff(
        fs: fs,
        left: left,
        right: right,
        reloadDiff: (_, __) async {
          reloadAttempts++;
          return reloadAttempts == 1 ? null : 'retry ok';
        },
      );
      final result = computeLineDiff(left, right);

      final applied = await cubit.applyDiffHunk(
        workspaceId: ws,
        diffKey: diffKey,
        result: result,
        block: result.blocks.single,
        discardDirtyIfNeeded: false,
      );

      expect(applied, isTrue);
      expect(fs.files[path], left);
      expect(cubit.state.snackbarMessage, 'diffReloadAfterSaveFailed');
      expect(cubit.state.bucket(ws).openDiffs[diffKey]?.diffText, 'initial');

      final retried = await cubit.retryDiffReload(ws, diffKey);
      expect(retried, isTrue);
      expect(cubit.state.bucket(ws).openDiffs[diffKey]?.diffText, 'retry ok');
    });

    test('closeDiff clears writable handle', () async {
      final fs = InMemoryFilesystem();
      final cubit = await cubitWithDiff(fs: fs, left: 'a', right: 'b');
      cubit.updateDiffCanonical(diffKey, 'dirty');
      cubit.closeDiff(ws, diffKey);

      expect(cubit.isDiffWritable(diffKey), isFalse);
      expect(cubit.isDiffDirty(diffKey), isFalse);
      expect(cubit.state.bucket(ws).dirtyDiffKeys, isEmpty);
    });

    test('discardDiffEdits resets the dirty canonical and reloads', () async {
      final cubit = EditorCubit(
        fs: InMemoryFilesystem(),
        storage: fakeHomeStorage(),
      );
      addTearDown(cubit.close);
      await cubit.bindWritableDiff(
        workspaceId: 'w',
        diffKey: '/repo/a.dart::scm.unstaged',
        absolutePath: '/repo/a.dart',
        lastLoadedCanonical: 'base\n',
      );
      cubit.updateDiffCanonical('/repo/a.dart::scm.unstaged', 'edited\n');
      expect(cubit.isDiffDirty('/repo/a.dart::scm.unstaged'), isTrue);

      await cubit.discardDiffEdits('w', '/repo/a.dart::scm.unstaged');

      expect(cubit.diffCanonicalFor('/repo/a.dart::scm.unstaged'), 'base\n');
      expect(cubit.isDiffDirty('/repo/a.dart::scm.unstaged'), isFalse);
    });

    test('closeDiffsForPath closes every diff of that file only', () async {
      final cubit = EditorCubit(
        fs: InMemoryFilesystem(),
        storage: fakeHomeStorage(),
      );
      addTearDown(cubit.close);
      cubit.openDiff(
        workspaceId: 'w',
        identity: const ScmDiffIdentity('/repo/a.dart', ScmDiffMode.unstaged),
        title: 'a.dart',
        diffText: '',
        reloadDiff: (_, _) async => '',
      );
      cubit.openDiff(
        workspaceId: 'w',
        identity: const ScmDiffIdentity('/repo/b.dart', ScmDiffMode.unstaged),
        title: 'b.dart',
        diffText: '',
        reloadDiff: (_, _) async => '',
      );

      cubit.closeDiffsForPath('w', '/repo/a.dart');

      final keys = cubit.state.bucket('w').openDiffs.keys;
      expect(keys, ['/repo/b.dart::scm.unstaged']);
    });
  });

  group('file and diff buffer sync', () {
    const path = '/repo/a.txt';
    const identity = ScmDiffIdentity(path, ScmDiffMode.unstaged);
    final diffKey = identity.storageKey;

    Future<EditorCubit> cubitWithOpenFileAndDiff({
      required InMemoryFilesystem fs,
      required String fileText,
      String? diffCanonical,
      DiffReload? reloadDiff,
    }) async {
      fs.files[path] = fileText;
      final cubit = EditorCubit(fs: fs, storage: fakeHomeStorage());
      addTearDown(cubit.close);
      await cubit.openFile(ws, path);
      cubit.openDiff(
        workspaceId: ws,
        identity: identity,
        title: 'a.txt',
        diffText: 'initial',
        reloadDiff: reloadDiff,
      );
      await cubit.bindWritableDiff(
        workspaceId: ws,
        diffKey: diffKey,
        absolutePath: path,
        lastLoadedCanonical: diffCanonical ?? fileText,
      );
      return cubit;
    }

    test(
      'diff apply syncs open file and clears file dirty with snackbar',
      () async {
        final fs = InMemoryFilesystem();
        const disk = 'a\nx\nc';
        const left = 'a\nb\nc';
        final cubit = await cubitWithOpenFileAndDiff(
          fs: fs,
          fileText: disk,
          diffCanonical: disk,
        );

        cubit.controllerFor(ws, path)!.text = 'stale file edit';
        await pumpEventQueue();
        expect(cubit.state.bucket(ws).isDirty(path), isTrue);

        final result = computeLineDiff(left, disk);
        final applied = await cubit.applyDiffHunk(
          workspaceId: ws,
          diffKey: diffKey,
          result: result,
          block: result.blocks.single,
          discardDirtyIfNeeded: false,
        );

        expect(applied, isTrue);
        expect(fs.files[path], left);
        expect(cubit.controllerFor(ws, path)?.text, left);
        expect(cubit.state.bucket(ws).isDirty(path), isFalse);
        expect(cubit.state.snackbarMessage, 'diffFileReloadedAfterDiffWrite');
      },
    );

    test(
      'diff save syncs open file and clears file dirty with snackbar',
      () async {
        final fs = InMemoryFilesystem();
        const disk = 'a\nx\nc';
        final cubit = await cubitWithOpenFileAndDiff(
          fs: fs,
          fileText: disk,
          diffCanonical: disk,
        );

        cubit.controllerFor(ws, path)!.text = 'stale file edit';
        await pumpEventQueue();
        cubit.updateDiffCanonical(diffKey, 'a\nsaved\nc');

        final saved = await cubit.saveDiffWorkingTree(ws, diffKey);

        expect(saved, isTrue);
        expect(fs.files[path], 'a\nsaved\nc');
        expect(cubit.controllerFor(ws, path)?.text, 'a\nsaved\nc');
        expect(cubit.state.bucket(ws).isDirty(path), isFalse);
        expect(cubit.state.snackbarMessage, 'diffFileReloadedAfterDiffWrite');
      },
    );

    test('saveFile returns false when writable diff is dirty', () async {
      final fs = InMemoryFilesystem();
      final cubit = await cubitWithOpenFileAndDiff(fs: fs, fileText: 'hello');

      cubit.updateDiffCanonical(diffKey, 'dirty diff');
      cubit.controllerFor(ws, path)!.text = 'edited file';
      await pumpEventQueue();

      expect(await cubit.saveFile(ws, path), isFalse);
      expect(fs.files[path], 'hello');
      expect(cubit.isDiffDirty(diffKey), isTrue);
      expect(cubit.state.bucket(ws).isDirty(path), isTrue);
    });

    test(
      'saveFile with discardDiffDirty reloads diff from saved file text',
      () async {
        final fs = InMemoryFilesystem();
        var reloadCount = 0;
        final cubit = await cubitWithOpenFileAndDiff(
          fs: fs,
          fileText: 'hello',
          reloadDiff: (_, __) async {
            reloadCount++;
            return 'reloaded after file save';
          },
        );

        cubit.updateDiffCanonical(diffKey, 'dirty diff');
        cubit.controllerFor(ws, path)!.text = 'saved from file';
        await pumpEventQueue();

        final saved = await cubit.saveFile(ws, path, discardDiffDirty: true);

        expect(saved, isTrue);
        expect(fs.files[path], 'saved from file');
        expect(reloadCount, 1);
        expect(cubit.isDiffDirty(diffKey), isFalse);
        expect(cubit.diffCanonicalFor(diffKey), 'saved from file');
        expect(
          cubit.state.bucket(ws).openDiffs[diffKey]?.diffText,
          'reloaded after file save',
        );
      },
    );

    test('saveFile reloads clean diff after file save', () async {
      final fs = InMemoryFilesystem();
      var reloadCount = 0;
      final cubit = await cubitWithOpenFileAndDiff(
        fs: fs,
        fileText: 'hello',
        reloadDiff: (_, __) async {
          reloadCount++;
          return 'reloaded after clean file save';
        },
      );

      cubit.controllerFor(ws, path)!.text = 'saved from file';
      await pumpEventQueue();
      expect(cubit.isDiffDirty(diffKey), isFalse);

      final saved = await cubit.saveFile(ws, path);

      expect(saved, isTrue);
      expect(fs.files[path], 'saved from file');
      expect(reloadCount, 1);
      expect(cubit.isDiffDirty(diffKey), isFalse);
      expect(cubit.diffCanonicalFor(diffKey), 'saved from file');
      expect(
        cubit.state.bucket(ws).openDiffs[diffKey]?.diffText,
        'reloaded after clean file save',
      );
    });
  });

  test('openFile rejects oversized images', () async {
    final fs = InMemoryFilesystem();
    fs.byteFiles['/repo/big.png'] = List<int>.filled(
      kEditorMaxImageBytes + 1,
      0,
    );
    final cubit = EditorCubit(fs: fs, storage: fakeHomeStorage());
    addTearDown(cubit.close);

    await cubit.openFile(ws, '/repo/big.png');
    expect(cubit.state.bucket(ws).openFilePaths, isEmpty);
    expect(
      cubit.state.bucket(ws).errorByPath['/repo/big.png'],
      EditorMessage.imageTooLarge,
    );
  });
}

class _FailingWriteFilesystem extends InMemoryFilesystem {
  @override
  Future<void> atomicWrite(String path, String content) async {
    throw Exception('disk full');
  }
}

class _GatedFilesystem extends InMemoryFilesystem {
  _GatedFilesystem(this._gate);

  final Completer<void> _gate;

  @override
  Future<FsStat> stat(String path) async {
    await _gate.future;
    return super.stat(path);
  }
}
