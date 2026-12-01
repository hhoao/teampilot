import 'dart:convert';
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('all operation kinds round-trip through the versioned codec', () {
    final operations = <ConfigOperation>[
      WriteJson(id: '1', path: _relative('a'), blobDigest: 'blob', mode: 420),
      MergeJson(id: '2', path: _relative('b'), blobDigest: 'blob'),
      WriteToml(id: '3', path: _relative('c'), blobDigest: 'blob'),
      MergeToml(id: '4', path: _relative('d'), blobDigest: 'blob'),
      WriteText(id: '5', path: _relative('e'), blobDigest: 'blob'),
      WriteBytes(id: '6', path: _relative('f'), blobDigest: 'blob'),
      LinkDirectory(id: '7', path: _relative('g'), target: _relative('shared')),
      MaterializeDirectory(
        id: '8',
        path: _relative('j'),
        source: _rooted('/external/skills'),
      ),
      EnsureDirectory(id: '9', path: _relative('k')),
      RenamePath(id: '10', from: _relative('l'), to: _relative('m')),
      SymlinkPath(
        id: '12',
        path: _relative('n'),
        target: _symlinkTarget('/external/target'),
      ),
      CopyFile(
        id: '13',
        source: _rooted('/external/file'),
        path: _relative('o'),
        mode: 384,
      ),
      CopyDirectory(
        id: '14',
        source: _rooted('/external/directory'),
        path: _relative('p'),
        excludedSegments: const ['.git'],
      ),
      RemovePath(id: '15', path: _relative('h'), recursive: false),
      WriteScript(id: '16', path: _relative('i'), blobDigest: 'blob'),
      AddEnvironment(id: '17', name: 'MODE', value: 'test'),
      RunArtifactStep(
        id: '18',
        stepId: 'install',
        idempotencyKey: 'key',
        arguments: const {'input': 'value'},
        environment: const {'TOKEN': 'non-secret'},
      ),
    ];
    for (final operation in operations) {
      expect(
        ConfigOperationCodec.fromJson(
          ConfigOperationCodec.toJson(operation),
          addressing: PathAddressing.posix,
        ),
        operation,
        reason: operation.runtimeType.toString(),
      );
    }
  });

  test(
    'ApplyPlan encoding is stable and round-trips blobs and preconditions',
    () {
      final blob = PlanBlob.fromBytes(utf8.encode('content'));
      final plan = ApplyPlan(
        workRoot: _rooted('/work'),
        operations: [
          WriteText(
            id: 'write',
            path: _relative('file'),
            blobDigest: blob.digest,
          ),
        ],
        blobs: [blob],
        preconditions: [
          PathExists(path: _relative('directory')),
          PathAbsent(path: _relative('absent')),
          PathIsFile(path: _relative('file'), sha256: 'digest'),
          PathIsDirectory(path: _relative('directory')),
        ],
      );

      final encoded = PlanCanonicalCodec.encode(plan);
      final decoded = PlanCanonicalCodec.decode(
        encoded,
        addressing: PathAddressing.posix,
      );

      expect(encoded, PlanCanonicalCodec.encode(decoded));
      expect(decoded, plan);
      expect(decoded.digest, plan.digest);
      expect(decoded.blobs.single.contentAddressed, true);
      expect((jsonDecode(encoded) as Map)['digest'], plan.digest);
    },
  );

  test('canonical digest ignores map insertion order', () {
    expect(
      PlanCanonicalCodec.digest({
        'b': 2,
        'a': {'d': 4, 'c': 3},
      }),
      PlanCanonicalCodec.digest({
        'a': {'c': 3, 'd': 4},
        'b': 2,
      }),
    );
  });

  test('codec rejects tampered plan digest', () {
    final plan = ApplyPlan(workRoot: _rooted('/work'), operations: const []);
    final json =
        jsonDecode(PlanCanonicalCodec.encode(plan)) as Map<String, Object?>;
    json['digest'] = 'tampered';
    expect(
      () => PlanCanonicalCodec.decode(
        jsonEncode(json),
        addressing: PathAddressing.posix,
      ),
      throwsA(
        isA<PlanApplyException>().having(
          (error) => error.code,
          'code',
          'digest_mismatch',
        ),
      ),
    );
  });

  test('codec rejects blob bytes that do not match their address', () {
    final blob = PlanBlob.fromBytes([1]);
    final plan = ApplyPlan(
      workRoot: _rooted('/work'),
      operations: const [],
      blobs: [blob],
    );
    final json =
        jsonDecode(PlanCanonicalCodec.encode(plan)) as Map<String, Object?>;
    ((json['blobs'] as List).single as Map)['bytes'] = base64Encode([2]);
    expect(
      () => PlanCanonicalCodec.decode(
        jsonEncode(json),
        addressing: PathAddressing.posix,
      ),
      throwsA(
        isA<PlanApplyException>().having(
          (error) => error.code,
          'code',
          'invalid_blob',
        ),
      ),
    );
  });

  test('plan collections and byte content are immutable snapshots', () {
    final source = <int>[1, 2];
    final blob = PlanBlob.fromBytes(source);
    source[0] = 9;
    final operations = <ConfigOperation>[];
    final plan = ApplyPlan(
      workRoot: _rooted('/work'),
      operations: operations,
      blobs: [blob],
    );
    operations.add(const AddEnvironment(id: 'late', name: 'A', value: 'b'));

    expect(blob.bytes, [1, 2]);
    expect(() => blob.bytes[0] = 7, throwsUnsupportedError);
    expect(blob.contentAddressed, true);
    expect(plan.operations, isEmpty);
    expect(() => plan.blobs.add(blob), throwsUnsupportedError);
    final excludedSegments = <String>['.git'];
    final copy = CopyDirectory(
      id: 'copy',
      source: _rooted('/source'),
      path: _relative('destination'),
      excludedSegments: excludedSegments,
    );
    excludedSegments.add('.dart_tool');
    expect(copy.excludedSegments, ['.git']);
    expect(() => copy.excludedSegments.add('build'), throwsUnsupportedError);
    expect(
      PlanBlob.fromBytes(Uint8List.fromList([1, 2])),
      PlanBlob.fromBytes([1, 2]),
    );
  });

  test('JSON and TOML codecs share recursive merge semantics', () {
    const codec = DartConfigFormatCodec();
    final merged = codec.mergeJson(
      {
        'nested': {'left': 1},
        'keep': true,
      },
      {
        'nested': {'right': 2},
      },
    );
    expect(merged, {
      'nested': {'left': 1, 'right': 2},
      'keep': true,
    });
    expect(codec.decodeJson(codec.encodeJson(merged)), merged);
    expect(codec.decodeToml(codec.encodeToml(merged)), merged);
  });
}

RelativePath _relative(String spelled) =>
    RelativePath.parse(spelled, addressing: PathAddressing.posix);

RootedPath _rooted(String spelled) =>
    RootedPath.inPlane(spelled, addressing: PathAddressing.posix);

SymlinkTarget _symlinkTarget(String spelled) =>
    SymlinkTarget.parse(spelled, addressing: PathAddressing.posix);
