import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/services/host/agent_runtime_host_adapters.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show PlanApplyException;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import '../../support/in_memory_filesystem.dart';
import '../../support/test_agent_catalog.dart';

void main() {
  test('plan operations run directly on the host filesystem', () async {
    final filesystem = InMemoryFilesystem();

    await filesystem.atomicWriteBytes('/tp/config.bin', [0, 1, 2, 255]);

    expect(await filesystem.readBytes('/tp/config.bin'), [0, 1, 2, 255]);
    expect((await filesystem.stat('/tp/config.bin')).isFile, isTrue);
    expect(await filesystem.canonicalPath('/tp/config.bin'), '/tp/config.bin');

    await filesystem.createSymlink(
      target: '/tp/config.bin',
      linkPath: '/tp/current',
    );
    expect(
      await filesystem.readSymlinkTarget('/tp/current'),
      '/tp/config.bin',
    );

    await filesystem.removePath('/tp/config.bin', recursive: false);
    expect((await filesystem.stat('/tp/config.bin')).exists, isFalse);
  });

  test('non-recursive removal refuses a directory', () async {
    final filesystem = InMemoryFilesystem();
    await filesystem.ensureDir('/tp/dir');

    await expectLater(
      filesystem.removePath('/tp/dir', recursive: false),
      throwsA(isA<PlanApplyException>()),
    );
  });

  test('file modes are advisory, not fatal', () async {
    final filesystem = InMemoryFilesystem();

    await filesystem.atomicWriteBytes('/tp/secret', [1], mode: 0x180);

    expect(await filesystem.readBytes('/tp/secret'), [1]);
  });

  test('process starter streams bytes and half-closes stdin', () async {
    final directory = await Directory.systemTemp.createTemp('agent-process-');
    addTearDown(() => directory.delete(recursive: true));
    final script = File(p.join(directory.path, 'echo.dart'));
    await script.writeAsString('''
import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  final input = await utf8.decoder.bind(stdin).join();
  stdout.write(input.toUpperCase());
}
''');
    final starter = LocalAgentProcessStarter(includeParentEnvironment: true);
    final io = await starter.start(
      executable: 'dart',
      arguments: [script.path],
      environment: const {},
      workingDirectory: directory.path,
    );

    io.write(Uint8List.fromList(utf8.encode('hello')));
    await io.closeInput();
    expect(io.pid, isNotNull);
    expect(io.pid, greaterThan(0));
    final output = await io.stdout.fold<List<int>>([], (bytes, chunk) {
      bytes.addAll(chunk);
      return bytes;
    });
    final error = await io.stderr.fold<List<int>>([], (bytes, chunk) {
      bytes.addAll(chunk);
      return bytes;
    });

    expect(utf8.decode(output), 'HELLO');
    expect(error, isEmpty);
    expect(await io.exitCode, 0);
    await io.close();
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('registry capability source excludes execution capabilities', () {
    final registry = TestAgentCatalog();
    registry.register(
      _Definition(const AgentId('fake'), [
        const _Capability(),
        _AcpCapability(),
        _HeadlessCapability(),
      ]),
    );
    final source = RegistryHostCapabilitySource(registry);

    expect(source.supports(AgentCapabilitySource), isTrue);
    expect(source.capabilitiesFor(const AgentId('fake')), hasLength(1));
    expect(
      source.capabilitiesFor(const AgentId('fake')).single,
      isA<_Capability>(),
    );
    expect(source.capabilitiesFor(const AgentId('missing')), isEmpty);
  });
}

final class _Definition implements TestCliTool {
  const _Definition(this.id, this.capabilities);

  @override
  final AgentId id;

  @override
  final Iterable<api.AgentCapability> capabilities;

  @override
  bool get isLaunchSupported => true;
}

final class _Capability implements api.AgentCapability {
  const _Capability();
}

final class _AcpCapability extends Fake implements api.AcpCapability {}

final class _HeadlessCapability extends Fake
    implements api.HeadlessCapability {}
