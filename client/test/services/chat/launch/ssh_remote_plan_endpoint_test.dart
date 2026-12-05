import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot/services/chat/launch/staging/manifest/ssh_remote_plan_endpoint.dart';

void main() {
  test('provisions helper once and sends canonical plan on stdin', () async {
    final transport = _FakeTransport();
    final endpoint = SshRemotePlanEndpoint(
      transport: transport,
      helper: ApplyPlanHelperBundle(
        linuxX64: _bytes('x64'),
        linuxArm64: _bytes('arm64'),
        linuxArm: _bytes('arm'),
      ),
    );
    final blob = PlanBlob.fromBytes(utf8.encode('hello'));
    final plan = ApplyPlan(
      workRoot: RootedPath.inPlane('/work', addressing: PathAddressing.posix),
      operations: [
        WriteBytes(
          id: 'write',
          path: RelativePath.parse('a.txt', addressing: PathAddressing.posix),
          blobDigest: blob.digest,
        ),
      ],
      blobs: [blob],
    );

    final first = await endpoint.execute(
      payload: PlanCanonicalCodec.encode(plan),
      rootIdentity: '/work',
    );
    final second = await endpoint.execute(
      payload: PlanCanonicalCodec.encode(plan),
      rootIdentity: '/work',
    );

    expect(first.status, ApplyStatus.completed);
    expect(second.status, ApplyStatus.completed);
    expect(transport.uploads, hasLength(1));
    expect(
      transport.commands.where((command) => command.contains('--version')),
      hasLength(1),
    );
    final requests = transport.stdin
        .whereType<Uint8List>()
        .map(utf8.decode)
        .toList();
    expect(requests, hasLength(2));
    expect(jsonDecode(requests.first)['digest'], plan.digest);
    expect(requests.every((request) => !request.contains('bash -s')), isTrue);
  });

  test('selects the 32-bit ARM helper for armv7 hosts', () async {
    final transport = _FakeTransport()..architecture = 'armv7l';
    final endpoint = SshRemotePlanEndpoint(
      transport: transport,
      helper: ApplyPlanHelperBundle(
        linuxX64: _bytes('x64'),
        linuxArm64: _bytes('arm64'),
        linuxArm: _bytes('arm'),
      ),
    );
    final plan = ApplyPlan(
      workRoot: RootedPath.inPlane('/work', addressing: PathAddressing.posix),
      operations: const [],
    );

    await endpoint.execute(
      payload: PlanCanonicalCodec.encode(plan),
      rootIdentity: '/work',
    );

    expect(transport.uploadedBytes.single, _bytes('arm'));
  });

  test('rejects helper version skew', () async {
    final transport = _FakeTransport()
      ..version = 'teampilot-apply-plan-helper 0';
    final endpoint = SshRemotePlanEndpoint(
      transport: transport,
      helper: ApplyPlanHelperBundle(
        linuxX64: _bytes('x64'),
        linuxArm64: _bytes('arm64'),
        linuxArm: _bytes('arm'),
      ),
    );
    final plan = ApplyPlan(
      workRoot: RootedPath.inPlane('/work', addressing: PathAddressing.posix),
      operations: const [],
    );

    await expectLater(
      endpoint.execute(
        payload: PlanCanonicalCodec.encode(plan),
        rootIdentity: '/work',
      ),
      throwsStateError,
    );
  });
}

Uint8List _bytes(String value) => Uint8List.fromList(utf8.encode(value));

final class _FakeTransport implements SshRemotePlanTransport {
  final commands = <String>[];
  final stdin = <List<int>>[];
  final uploads = <String>[];
  final uploadedBytes = <Uint8List>[];
  String architecture = 'x86_64';
  String version = 'teampilot-apply-plan-helper 1';

  @override
  Future<bool> exists(String path) async => uploads.contains(path);

  @override
  Future<SshRemotePlanCommandResult> run(
    String command, {
    List<int>? stdin,
  }) async {
    commands.add(command);
    if (stdin != null) this.stdin.add(stdin);
    if (command == 'uname -m') {
      return SshRemotePlanCommandResult(
        exitCode: 0,
        stdout: '$architecture\n',
        stderr: '',
      );
    }
    if (command.startsWith('printf')) {
      return const SshRemotePlanCommandResult(
        exitCode: 0,
        stdout: '/home/alice\n',
        stderr: '',
      );
    }
    if (command.contains('--version')) {
      return SshRemotePlanCommandResult(
        exitCode: 0,
        stdout: '$version\n',
        stderr: '',
      );
    }
    if (command.contains('--root')) {
      return SshRemotePlanCommandResult(
        exitCode: 0,
        stdout:
            '${jsonEncode(ApplyResult(status: ApplyStatus.completed).toJson())}\n',
        stderr: '',
      );
    }
    return const SshRemotePlanCommandResult(
      exitCode: 0,
      stdout: '',
      stderr: '',
    );
  }

  @override
  Future<void> writeBytes(String path, Uint8List bytes) async {
    uploads.add(path);
    uploadedBytes.add(bytes);
  }
}
