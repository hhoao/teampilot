import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/ai_feature_setting.dart';
import 'package:teampilot/services/ai_generation/headless_ai_service.dart';
import 'package:teampilot/services/cli/registry/launch/cli_launch_arg_assembler.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../support/in_memory_filesystem.dart';

/// Provisioning that reports missing credentials, to exercise the service's
/// not-ready branch without touching storage.
class _NotReadyProvision implements HeadlessCapability {
  const _NotReadyProvision();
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
    CliHeadlessLaunchContext context,
  ) => const [];
  @override
  List<HeadlessConfigFile> configFiles(HeadlessRunContext ctx) => const [];
  @override
  String extractText(ProcessResult result) => throw UnimplementedError();
  @override
  String? streamResultText(String line) => null;
  @override
  Future<HeadlessProvisionResult> provision(
    HeadlessProvisionContext ctx,
  ) async => const HeadlessProvisionResult(
    credentialsReady: false,
    warnings: ['claude_credentials_missing'],
  );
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

  test('throws when credentials are not provisioned', () async {
    final service = HeadlessAiService(
      resolveProvisionCapability: (_) => const _NotReadyProvision(),
      resolveProvider: (_, __) async => null,
      resolveExecutable: (name) async => name,
      tempDirFactory: () async => tempRoot.createTempSync('run_'),
      storage: fakeHomeStorage(),
    );

    expect(
      () => service.run(setting: setting(), prompt: 'p'),
      throwsA(
        isA<HeadlessAiException>().having(
          (e) => e.message,
          'message',
          contains('Provider'),
        ),
      ),
    );
  });

  test('throws when executable is not found', () async {
    final service = HeadlessAiService(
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
