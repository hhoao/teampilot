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
    final service = CodexModelsService(
      fs: fs,
      basePath: '/app',
      executable: 'codex',
      processRunner: (executable, arguments, {environment, workingDirectory}) async {
        calls++;
        expect(executable, 'codex');
        expect(arguments, ['debug', 'models']);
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
  });
}
