import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/ai_feature_setting.dart';
import 'package:teampilot/services/ai_generation/headless_ai_service.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../support/in_memory_filesystem.dart';

/// Provisioning with an injectable semantic result, without touching storage.
class _ProvisioningCapability implements HeadlessCapability {
  const _ProvisioningCapability(this.result);

  final HeadlessProvisionResult result;

  @override
  bool get isSupported => true;
  @override
  bool get supportsStreaming => false;
  @override
  bool get supportsPromptStdin => false;
  @override
  String get executable => 'claude';
  @override
  Map<String, String> buildEnvironment(HeadlessLaunchContext context) =>
      const {};
  @override
  Iterable<CliLaunchArgContribution> buildHeadlessLaunchArgs(
    HeadlessLaunchContext context,
  ) => const [];
  @override
  List<HeadlessConfigFile> configFiles(HeadlessLaunchContext ctx) => const [];
  @override
  String extractText(ProcessResult result) => throw UnimplementedError();
  @override
  String? streamResultText(String line) => null;
  @override
  Future<HeadlessProvisionResult> provision(HeadlessLaunchContext ctx) async =>
      result;
}

void main() {
  late Directory tempRoot;

  setUp(
    () => tempRoot = Directory.systemTemp.createTempSync('tp_headless_test_'),
  );
  tearDown(() {
    if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
  });

  AiFeatureSetting setting({String effort = ''}) => AiFeatureSetting(
    cli: AgentId('claude'),
    providerId: 'claude-official',
    model: 'sonnet',
    effort: effort,
  );

  test('runs the resolved invocation and returns extracted text', () async {
    late String ranExecutable;
    late List<String> ranArgs;
    final service = HeadlessAiService(
      registry: AgentCatalog.instance,
      resolveProvisionCapability: (_) => null,
      resolveProvider: (_, __) async => null,
      resolveExecutable: (name) async => '/usr/bin/$name',
      tempDirFactory: () async => tempRoot.createTempSync('run_'),
      runRuntime: (execution, {required onLine}) async {
        ranExecutable = execution.executable;
        final tool = execution.registry.tryGet(
          AgentId(execution.context.agent),
        )!;
        ranArgs = const CliLaunchArgAssembler().assembleHeadless(
          tool,
          execution.context,
        );
        return (
          text: 'feat: x',
          rawStdout: '{"result":"feat: x"}',
          exitCode: 0,
        );
      },
      storage: fakeHomeStorage(),
    );

    final result = await service.run(
      setting: setting(),
      prompt: 'p',
      expectJson: true,
    );

    expect(ranExecutable, '/usr/bin/claude');
    expect(ranArgs, contains('--output-format'));
    expect(result.text, 'feat: x');
    expect(result.exitCode, 0);
  });

  const provisionMessages = {
    HeadlessProvisionStatus.providerMissing:
        'Provider configuration is missing for claude.',
    HeadlessProvisionStatus.credentialsMissing:
        'Provider credentials are not linked for claude. '
        'Open Providers and link or import credentials for this provider.',
    HeadlessProvisionStatus.unavailable:
        'Provider is not ready for headless claude.',
  };

  for (final streaming in [false, true]) {
    for (final status in HeadlessProvisionStatus.values) {
      test('${streaming ? 'runStreaming' : 'run'} handles ${status.name} '
          'from provisioning status, not warnings', () async {
        var ran = false;
        final service = HeadlessAiService(
          registry: AgentCatalog.instance,
          resolveProvisionCapability: (_) => _ProvisioningCapability(
            HeadlessProvisionResult(
              status: status,
              warnings: const ['diagnostic-only'],
            ),
          ),
          resolveProvider: (_, __) async => null,
          resolveExecutable: (name) async => name,
          tempDirFactory: () async => tempRoot.createTempSync('run_'),
          runRuntime: (execution, {required onLine}) async {
            ran = true;
            return (text: status.name, rawStdout: '', exitCode: 0);
          },
          storage: fakeHomeStorage(),
        );

        final call = streaming
            ? service.runStreaming(
                setting: setting(),
                prompt: 'p',
                onEvent: (_) {},
              )
            : service.run(setting: setting(), prompt: 'p');

        if (status == HeadlessProvisionStatus.ready) {
          expect((await call).text, HeadlessProvisionStatus.ready.name);
        } else {
          await expectLater(
            call,
            throwsA(
              isA<HeadlessAiException>()
                  .having((e) => e.provisionStatus, 'provisionStatus', status)
                  .having(
                    (e) => e.message,
                    'message',
                    provisionMessages[status],
                  ),
            ),
          );
        }
        expect(ran, status == HeadlessProvisionStatus.ready);
      });
    }
  }

  test('throws when executable is not found', () async {
    final service = HeadlessAiService(
      registry: AgentCatalog.instance,
      resolveProvisionCapability: (_) => null,
      resolveProvider: (_, __) async => null,
      resolveExecutable: (_) async => null,
      tempDirFactory: () async => tempRoot.createTempSync('run_'),
      storage: fakeHomeStorage(),
    );

    expect(
      () => service.run(setting: setting(), prompt: 'p'),
      throwsA(isA<HeadlessAiException>()),
    );
  });

  test('throws on non-zero exit code', () async {
    final service = HeadlessAiService(
      registry: AgentCatalog.instance,
      resolveProvisionCapability: (_) => null,
      resolveProvider: (_, __) async => null,
      resolveExecutable: (name) async => name,
      tempDirFactory: () async => tempRoot.createTempSync('run_'),
      runRuntime: (execution, {required onLine}) async =>
          throw StateError('boom'),
      storage: fakeHomeStorage(),
    );

    expect(
      () => service.run(setting: setting(), prompt: 'p'),
      throwsA(
        isA<HeadlessAiException>().having(
          (e) => e.message,
          'message',
          contains('boom'),
        ),
      ),
    );
  });

  test('long prompt on a stdin-capable CLI goes via stdin, not argv', () async {
    final longPrompt = 'x' * 2500;
    late List<String> ranArgs;
    final service = HeadlessAiService(
      registry: AgentCatalog.instance,
      resolveProvisionCapability: (_) => null,
      resolveProvider: (_, __) async => null,
      resolveExecutable: (name) async => name,
      tempDirFactory: () async => tempRoot.createTempSync('run_'),
      runRuntime: (execution, {required onLine}) async {
        final tool = execution.registry.tryGet(
          AgentId(execution.context.agent),
        )!;
        ranArgs = const CliLaunchArgAssembler().assembleHeadless(
          tool,
          execution.context,
        );
        expect(execution.context.promptViaStdin, isTrue);
        return (text: 'feat: x', rawStdout: '', exitCode: 0);
      },
      storage: fakeHomeStorage(),
    );

    await service.run(setting: setting(), prompt: longPrompt);

    expect(ranArgs.contains(longPrompt), isFalse);
  });

  test('long prompt on a CLI without stdin support stays on argv', () async {
    final longPrompt = 'x' * 2500;
    late List<String> ranArgs;
    final service = HeadlessAiService(
      registry: AgentCatalog.instance,
      resolveProvisionCapability: (_) => null,
      resolveProvider: (_, __) async => null,
      resolveExecutable: (name) async => name,
      tempDirFactory: () async => tempRoot.createTempSync('run_'),
      runRuntime: (execution, {required onLine}) async {
        final tool = execution.registry.tryGet(
          AgentId(execution.context.agent),
        )!;
        ranArgs = const CliLaunchArgAssembler().assembleHeadless(
          tool,
          execution.context,
        );
        expect(execution.context.promptViaStdin, isFalse);
        return (text: 'ok', rawStdout: '', exitCode: 0);
      },
      storage: fakeHomeStorage(),
    );

    await service.run(
      setting: AiFeatureSetting(
        cli: AgentId('opencode'),
        providerId: 'p',
        model: 'm',
      ),
      prompt: longPrompt,
    );

    expect(ranArgs.contains(longPrompt), isTrue);
  });

  test('short prompt stays on argv for a stdin-capable CLI', () async {
    late List<String> ranArgs;
    final service = HeadlessAiService(
      registry: AgentCatalog.instance,
      resolveProvisionCapability: (_) => null,
      resolveProvider: (_, __) async => null,
      resolveExecutable: (name) async => name,
      tempDirFactory: () async => tempRoot.createTempSync('run_'),
      runRuntime: (execution, {required onLine}) async {
        final tool = execution.registry.tryGet(
          AgentId(execution.context.agent),
        )!;
        ranArgs = const CliLaunchArgAssembler().assembleHeadless(
          tool,
          execution.context,
        );
        expect(execution.context.promptViaStdin, isFalse);
        return (text: 'feat: x', rawStdout: '', exitCode: 0);
      },
      storage: fakeHomeStorage(),
    );

    await service.run(setting: setting(), prompt: 'short prompt');

    expect(ranArgs.contains('short prompt'), isTrue);
  });
}
