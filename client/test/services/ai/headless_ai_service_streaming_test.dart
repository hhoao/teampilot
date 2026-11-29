import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/ai_feature_setting.dart';
import 'package:teampilot/services/ai_generation/headless_ai_service.dart';
import '../../support/in_memory_filesystem.dart';

void main() {
  test(
    'runStreaming emits each line via onEvent and returns result text',
    () async {
      final lines = <String>[];
      final svc = HeadlessAiService(
        registry: AgentCatalog.instance,
        resolveProvider: (_, __) async => null,
        resolveExecutable: (name) async => '/usr/bin/$name',
        resolveProvisionCapability: (_) => null,
        runRuntime: (execution, {required onLine}) async {
          onLine('{"type":"assistant","text":"thinking"}');
          onLine('{"type":"result","result":"{\\"members\\":[]}"}');
          return (
            text: '{"members":[]}',
            rawStdout: '{"type":"result","result":"{\\"members\\":[]}"}',
            exitCode: 0,
          );
        },
        storage: fakeHomeStorage(),
      );

      final result = await svc.runStreaming(
        setting: const AiFeatureSetting(
          cli: AgentId('claude'),
          providerId: 'p',
          model: 'sonnet',
        ),
        prompt: 'make a team',
        onEvent: (line) => lines.add(line),
      );

      // empty line skipped, two events delivered
      expect(lines, hasLength(2));
      expect(result.text, '{"members":[]}');
    },
  );

  test('runStreaming throws on non-zero exit', () async {
    final svc = HeadlessAiService(
      registry: AgentCatalog.instance,
      resolveProvider: (_, __) async => null,
      resolveExecutable: (name) async => '/usr/bin/$name',
      resolveProvisionCapability: (_) => null,
      runRuntime: (execution, {required onLine}) async =>
          throw StateError('exit 2'),
      storage: fakeHomeStorage(),
    );

    expect(
      () => svc.runStreaming(
        setting: const AiFeatureSetting(
          cli: AgentId('claude'),
          providerId: 'p',
          model: 'sonnet',
        ),
        prompt: 'x',
        onEvent: (_) {},
      ),
      throwsA(isA<HeadlessAiException>()),
    );
  });

  test('runStreaming routes a long prompt via stdin', () async {
    final longPrompt = 'x' * 2500;
    late bool promptViaStdin;
    final svc = HeadlessAiService(
      registry: AgentCatalog.instance,
      resolveProvider: (_, __) async => null,
      resolveExecutable: (name) async => '/usr/bin/$name',
      resolveProvisionCapability: (_) => null,
      runRuntime: (execution, {required onLine}) async {
        promptViaStdin = execution.context.promptViaStdin;
        onLine('{"type":"result","result":"ok"}');
        return (text: 'ok', rawStdout: '', exitCode: 0);
      },
      storage: fakeHomeStorage(),
    );

    final result = await svc.runStreaming(
      setting: const AiFeatureSetting(
        cli: AgentId('claude'),
        providerId: 'p',
        model: 'sonnet',
      ),
      prompt: longPrompt,
      onEvent: (_) {},
    );

    expect(promptViaStdin, isTrue);
    expect(result.text, 'ok');
  });
}
