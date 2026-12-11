import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/storage_maintenance/directory_sizer.dart';

import '../../support/in_memory_filesystem.dart';

void main() {
  const sizer = DirectorySizer();
  late InMemoryFilesystem fs;

  setUp(() => fs = InMemoryFilesystem());

  test('sums file bytes and counts entries', () async {
    await fs.writeString('/s/a.txt', 'aaaa'); // 4
    await fs.writeString('/s/nested/b.txt', 'bbbbbb'); // 6

    final measure = await sizer.measure(fs, '/s');

    expect(measure.bytes, 10);
    expect(measure.files, 2);
    expect(measure.dirs, 1);
  });

  test('does not follow symlinks or count their targets', () async {
    await fs.writeString('/s/real/c.txt', 'cccc'); // 4
    await fs.ensureDir('/shared');
    await fs.writeString('/shared/big.bin', 'x' * 1000);
    await fs.createSymlink(target: '/shared', linkPath: '/s/link');

    final measure = await sizer.measure(fs, '/s');

    expect(measure.bytes, 4);
    expect(measure.files, 1);
  });

  test('reports each file path relative to the root', () async {
    await fs.writeString('/s/runtime/tool/logs/a.log', 'abc');
    final seen = <String, int>{};

    await sizer.measure(fs, '/s', onFile: (path, bytes) => seen[path] = bytes);

    expect(seen, {'runtime/tool/logs/a.log': 3});
  });

  test('stops early when cancelled', () async {
    for (var i = 0; i < 50; i++) {
      await fs.writeString('/s/d$i/f.txt', 'xx');
    }
    var calls = 0;

    final measure = await sizer.measure(
      fs,
      '/s',
      isCancelled: () => ++calls > 3,
    );

    expect(measure.bytes, lessThan(100));
  });

  test('missing root measures zero', () async {
    expect((await sizer.measure(fs, '/nope')).bytes, 0);
  });

  test('emits progress while walking a 400-file tree', () async {
    for (var i = 0; i < 400; i++) {
      await fs.writeString('/s/d${i % 4}/f$i.txt', 'xx');
    }
    final reported = <int>[];

    final measure = await sizer.measure(
      fs,
      '/s',
      onProgress: (progress) => reported.add(progress.bytes),
    );

    expect(reported, isNotEmpty);
    expect(reported.last, 800);
    expect(measure.bytes, 800);
  });
}
