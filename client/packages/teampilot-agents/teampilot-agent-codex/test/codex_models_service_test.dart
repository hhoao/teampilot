import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_codex/teampilot_agent_codex.dart';

import 'support/in_memory_filesystem.dart';

void main() {
  late InMemoryFilesystem fs;

  setUp(() {
    fs = InMemoryFilesystem();
  });

  test('two provider ids share one probe and one cache entry', () async {
    var calls = 0;
    const probeHome = '/app/cache/codex_models/probe_home';
    final service = CodexModelsService(
      fs: fs,
      basePath: '/app',
      executable: 'codex',
      processRunner:
          (executable, arguments, {environment, workingDirectory}) async {
            calls++;
            expect(executable, 'codex');
            expect(arguments, ['debug', 'models']);
            expect(environment?['CODEX_HOME'], probeHome);
            expect(workingDirectory, probeHome);
            return const CodexModelsProcessResult(
              exitCode: 0,
              stdout: '{"models":[{"slug":"m1"}]}',
              stderr: '',
            );
          },
    );

    await service.ensureLoaded(providerId: 'a');
    await service.ensureLoaded(providerId: 'b');

    expect(calls, 1, reason: 'the probe is CLI-global');
    expect(service.modelIdsFor(providerId: 'a'), ['m1']);
    expect(service.modelIdsFor(providerId: 'b'), ['m1']);
    expect(
      fs.files.keys,
      contains('/app/cache/codex_models/codex-cli.json'),
      reason: 'the single entry is stored under the CLI-global name',
    );
    expect(
      fs.files.keys.where(
        (path) => path.endsWith('/a.json') || path.endsWith('/b.json'),
      ),
      isEmpty,
      reason: 'no per-provider cache files',
    );
  });

  test('probe home has no model_provider / model_catalog_json', () async {
    final service = CodexModelsService(
      fs: fs,
      basePath: '/app',
      executable: 'codex',
      processRunner: (executable, arguments, {environment, workingDirectory}) async =>
          const CodexModelsProcessResult(
            exitCode: 0,
            stdout: '{"models":[{"slug":"m1"}]}',
            stderr: '',
          ),
    );

    await service.ensureLoaded(providerId: 'a', forceRefresh: true);

    final config = fs.files['/app/cache/codex_models/probe_home/config.toml'];
    expect(config, isNotNull);
    expect(
      config,
      isNot(matches(RegExp(r'^\s*model_provider\s*=', multiLine: true))),
    );
    expect(
      config,
      isNot(matches(RegExp(r'^\s*model_catalog_json\s*=', multiLine: true))),
    );
    expect(
      fs.directories,
      contains('/app/cache/codex_models/probe_home'),
      reason: 'the isolated home is a real directory for the CLI',
    );
  });

  test('concurrent loads for two provider ids dedupe to one probe', () async {
    final gate = Completer<CodexModelsProcessResult>();
    var calls = 0;
    final service = CodexModelsService(
      fs: fs,
      basePath: '/app',
      executable: 'codex',
      processRunner: (executable, arguments, {environment, workingDirectory}) {
        calls++;
        return gate.future;
      },
    );

    final loads = [
      service.ensureLoaded(providerId: 'a'),
      service.ensureLoaded(providerId: 'b'),
    ];
    await pumpEventQueue();
    expect(calls, 1, reason: 'one in-flight probe serves both providers');

    gate.complete(
      const CodexModelsProcessResult(
        exitCode: 0,
        stdout: '{"models":[{"slug":"m1"}]}',
        stderr: '',
      ),
    );
    await Future.wait(loads);

    expect(service.modelIdsFor(providerId: 'a'), ['m1']);
    expect(service.modelIdsFor(providerId: 'b'), ['m1']);
  });
}
