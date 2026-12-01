import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/launch/staging/manifest/apply_plan.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show
        AbsoluteSymlinkTarget,
        PathAddressing,
        PathFormatException,
        RelativePath,
        RootedPath,
        SymlinkTarget;

void main() {
  const addressing = PathAddressing.posix;

  RootedPath posix(String spelled) =>
      RootedPath.inPlane(spelled, addressing: addressing);

  test('json roundtrip keeps protocolVersion 2 and op order', () {
    final plan = ApplyPlan(
      workRoot: posix('/work'),
      ops: [
        ApplyEnsureDir(posix('/work/a')),
        ApplyWriteInline(path: posix('/work/a/f.txt'), content: 'hi'),
        ApplyWriteBlob(path: posix('/work/a/b.bin'), sha256: 'ab' * 32),
        ApplyTree(
          dest: posix('/work/t'),
          entries: [
            ApplyTreeEntry(
              rel: RelativePath.parse('x', addressing: addressing),
              sha256: 'cd' * 32,
            ),
          ],
        ),
        ApplySymlink(
          linkPath: posix('/work/l'),
          target: SymlinkTarget.parse('/work/t', addressing: addressing),
        ),
        ApplyRemove(posix('/work/old')),
        ApplyRename(from: posix('/work/a'), to: posix('/work/b')),
      ],
    );
    final decoded = ApplyPlan.fromJson(plan.toJson(), addressing: addressing);
    // A value layer change bumps the version: the JSON shape did not move, but
    // canonical spellings mean a stored plan's digest can.
    expect(applyPlanProtocolVersion, 2);
    expect(decoded.protocolVersion, applyPlanProtocolVersion);
    expect(decoded.workRoot, posix('/work'));
    expect(decoded.ops, hasLength(7));
    expect(decoded.ops[0], isA<ApplyEnsureDir>());
    expect(decoded.ops[4], isA<ApplySymlink>());
    final tree = decoded.ops[3] as ApplyTree;
    expect(
      tree.entries.single.rel,
      RelativePath.parse('x', addressing: addressing),
    );
    final link = decoded.ops[4] as ApplySymlink;
    expect(link.target, isA<AbsoluteSymlinkTarget>());
    expect(link.target.canonical, '/work/t');
  });

  test('sandbox rejects a path outside workRoot', () {
    // A dot segment is resolved when the value is built, so `..` cannot be
    // carried in a path at all — a spelling that climbs out is the root's
    // business to reject, not an extra check at apply time.
    expect(
      () => assertApplyPath(
        path: posix('/work/../etc/passwd'),
        workRoot: posix('/work'),
      ),
      throwsStateError,
    );
    expect(
      () =>
          assertApplyPath(path: posix('/etc/passwd'), workRoot: posix('/work')),
      throwsStateError,
    );
    // NUL is unrepresentable in a path value, so the rejection moved to
    // construction — one place instead of every apply site.
    expect(
      () => RootedPath.inPlane('/work/a\x00b', addressing: addressing),
      throwsA(isA<PathFormatException>()),
    );
    expect(posix('/work/a/../b'), posix('/work/b'));
    assertApplyPath(path: posix('/work'), workRoot: posix('/work'));
    assertApplyPath(path: posix('/work/a/b'), workRoot: posix('/work'));
  });

  test('sandbox allows Windows CLI runtime homes outside workRoot', () {
    const windows = PathAddressing.windows;
    assertApplyPath(
      path: RootedPath.inPlane(
        r'C:\Users\runneradmin\AppData\Local\com.hhoa.teampilot'
        r'\cli-runtime-homes\cursor\abc\home',
        addressing: windows,
      ),
      workRoot: RootedPath.inPlane(r'C:\tp\app-data', addressing: windows),
    );
  });

  test('fromJson rejects missing or unsupported protocolVersion', () {
    final base = ApplyPlan(workRoot: posix('/work'), ops: const []).toJson();
    base.remove('protocolVersion');
    expect(
      () => ApplyPlan.fromJson(base, addressing: addressing),
      throwsStateError,
    );

    final unsupported = ApplyPlan(
      workRoot: posix('/work'),
      ops: const [],
    ).toJson()..['protocolVersion'] = 1;
    expect(
      () => ApplyPlan.fromJson(unsupported, addressing: addressing),
      throwsStateError,
    );
  });

  test('utf8 writeFile threshold is 4096', () {
    expect(utf8.encode('a' * applyPlanInlineLimitBytes).length, 4096);
  });
}
