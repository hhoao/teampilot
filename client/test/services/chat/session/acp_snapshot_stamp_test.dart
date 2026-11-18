import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/conversation/history/acp_seat_transcript_reader.dart';
import 'package:teampilot/services/io/filesystem.dart';

FsStat _stat({int? size, DateTime? mtime}) =>
    FsStat(kind: FsEntityKind.file, size: size, mtime: mtime);

void main() {
  final t0 = DateTime.utc(2026, 11, 18, 10);

  test('same size and mtime match', () {
    expect(
      sameAcpSnapshotStamp(_stat(size: 10, mtime: t0), _stat(size: 10, mtime: t0)),
      isTrue,
    );
  });

  test('no previous stamp never matches', () {
    expect(sameAcpSnapshotStamp(_stat(size: 10, mtime: t0), null), isFalse);
  });

  test('a grown file does not match', () {
    expect(
      sameAcpSnapshotStamp(_stat(size: 11, mtime: t0), _stat(size: 10, mtime: t0)),
      isFalse,
    );
  });

  test('a newer mtime does not match', () {
    expect(
      sameAcpSnapshotStamp(
        _stat(size: 10, mtime: t0.add(const Duration(seconds: 1))),
        _stat(size: 10, mtime: t0),
      ),
      isFalse,
    );
  });

  test('a missing mtime degrades to reading every poll', () {
    expect(
      sameAcpSnapshotStamp(_stat(size: 10), _stat(size: 10, mtime: t0)),
      isFalse,
    );
    expect(
      sameAcpSnapshotStamp(_stat(size: 10, mtime: t0), _stat(size: 10)),
      isFalse,
    );
  });
}