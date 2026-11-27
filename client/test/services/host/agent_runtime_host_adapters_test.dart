import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot/services/host/agent_runtime_host_adapters.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import '../../support/in_memory_filesystem.dart';

void main() {
  test('filesystem adapter preserves bytes and link semantics', () async {
    final filesystem = InMemoryFilesystem();
    final adapter = AgentFilesystemAdapter(filesystem);

    await adapter.atomicWriteBytes('/tp/config.bin', [0, 1, 2, 255]);

    expect(await adapter.readBytes('/tp/config.bin'), [0, 1, 2, 255]);
    expect((await adapter.stat('/tp/config.bin')).isFile, isTrue);
    expect(await adapter.canonicalPath('/tp/config.bin'), '/tp/config.bin');

    await adapter.createLink(target: '/tp/config.bin', linkPath: '/tp/current');
    expect(await adapter.readLink('/tp/current'), '/tp/config.bin');

    await adapter.remove('/tp/config.bin', recursive: false);
    expect((await adapter.stat('/tp/config.bin')).exists, isFalse);
  });

  test('filesystem adapter rejects non-recursive directory removal', () async {
    final filesystem = InMemoryFilesystem();
    final adapter = AgentFilesystemAdapter(filesystem);
    await adapter.ensureDir('/tp/dir');

    await expectLater(
      adapter.remove('/tp/dir', recursive: false),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('filesystem adapter fails closed for unsupported file modes', () async {
    final adapter = AgentFilesystemAdapter(InMemoryFilesystem());

    await expectLater(
      adapter.atomicWriteBytes('/tp/secret', [1], mode: 0x180),
      throwsA(isA<UnsupportedError>()),
    );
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
    final registry = CliToolRegistry();
    registry.register(
      _Definition(const AgentId('fake'), [
        const _Capability(),
        _AcpCapability(),
        _HeadlessCapability(),
        const api.CliTransportCapability(supported: {}),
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

final class _Definition implements api.CliToolDefinition {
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
