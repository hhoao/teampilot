import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/models/ai_feature_setting.dart';
import 'package:teampilot/services/ai_generation/headless_ai_service.dart';
import 'package:teampilot/services/agent_runtime/production_agent_runtime.dart';
import 'package:teampilot/services/host/app_host_environment.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage/runtime_context.dart';
import '../../support/test_agent_catalog.dart';

void main() {
  late Directory root;
  late File script;
  late File launcher;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('tp_headless_runtime_');
    script = File(p.join(root.path, 'fake_headless.dart'));
    await script.writeAsString('''
import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  final prompt = await stdin.transform(utf8.decoder).join();
  stdout.writeln(jsonEncode({
    'type': 'result',
    'result': 'answer: \$prompt',
  }));
}
''');
    // The service spawns the launcher directly; Windows cannot execute a
    // `#!` script, so use the native batch wrapper there.
    if (Platform.isWindows) {
      launcher = File(p.join(root.path, 'fake_headless.bat'));
      await launcher.writeAsString(
        '@echo off\r\n'
        'dart "%~dp0fake_headless.dart" %*\r\n',
      );
    } else {
      launcher = File(p.join(root.path, 'fake_headless.sh'));
      await launcher.writeAsString(
        '#!/bin/sh\nexec dart "${script.path}" "\$@"\n',
      );
      await Process.run('chmod', ['+x', launcher.path]);
    }
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('service executes the package runtime with a real process', () async {
    final storage = HomeStorage(
      RuntimeContext(
        target: RuntimeTarget.local(),
        filesystem: LocalFilesystem(),
        home: root.path,
        cwd: root.path,
        appDataRoot: p.join(root.path, 'app-data'),
        paths: AppPaths(p.join(root.path, 'app-data')),
      ),
    );
    final registry = TestAgentCatalog()
      ..register(_Tool(_FakeHeadlessCapability(script.path)));
    final owner = ProductionAgentRuntimeOwner(
      storage: storage,
      registry: registry,
      hostEnvironment: buildAppHostEnvironment(
        storage: storage,
        registry: registry,
        sessionCapability: registry.lifecycleFor,
        linkedCredentialLookup: null,
      ),
      hostCapabilities: {
        const AgentId('claude'): [_FakeHeadlessCapability(script.path)],
      },
    );
    await owner.start();
    addTearDown(owner.close);
    final service = HeadlessAiService(
      storage: storage,
      runtimeOwner: owner,
      registry: registry,
      resolveProvisionCapability: (_) => _FakeHeadlessCapability(script.path),
      resolveProvider: (_, __) async => null,
      resolveExecutable: (_) async => launcher.path,
      tempDirFactory: () => root.createTemp('config_'),
    );
    final lines = <String>[];
    final prompt = 'x' * 2100;

    final firstRuntime = owner.current;
    final result = await service.runStreaming(
      setting: const AiFeatureSetting(
        cli: AgentId('claude'),
        providerId: 'fake',
        model: 'fake',
      ),
      prompt: prompt,
      onEvent: lines.add,
    );

    expect(result.text, 'answer: $prompt');
    expect(result.exitCode, 0);
    expect(lines, hasLength(1));
    expect(jsonDecode(lines.single), {
      'type': 'result',
      'result': 'answer: $prompt',
    });
    expect(
      Directory(
        p.join(storage.paths.basePath, 'runtime-events-v2'),
      ).existsSync(),
      isTrue,
    );

    await service.runStreaming(
      setting: const AiFeatureSetting(
        cli: AgentId('claude'),
        providerId: 'fake',
        model: 'fake',
      ),
      prompt: prompt,
      onEvent: (_) {},
    );
    expect(owner.current, same(firstRuntime));

    await storage.swap(_context(p.join(root.path, 'app-data-swapped')));
    await owner.idle;
    expect(owner.current, isNot(same(firstRuntime)));
    expect(owner.current!.environment.revision, 1);
  });
}

RuntimeContext _context(String root) => RuntimeContext(
  target: RuntimeTarget.local(),
  filesystem: LocalFilesystem(),
  home: root,
  cwd: root,
  appDataRoot: root,
  paths: AppPaths(root),
);

final class _Tool implements TestCliTool {
  const _Tool(this.headless);

  final HeadlessCapability headless;

  @override
  AgentId get id => const AgentId('claude');

  @override
  bool get isLaunchSupported => true;

  @override
  Iterable<AgentCapability> get capabilities => [
    headless,
    const AcpAskFullAccessCliLaunchSecurityCapability(),
  ];
}

final class _FakeHeadlessCapability implements HeadlessCapability {
  const _FakeHeadlessCapability(this.scriptPath);

  final String scriptPath;

  @override
  bool get isSupported => true;

  @override
  bool get supportsStreaming => true;

  @override
  bool get supportsPromptStdin => true;

  @override
  String get executable => 'dart';

  @override
  Map<String, String> buildEnvironment(HeadlessLaunchContext context) => {};

  @override
  Iterable<CliLaunchArgContribution> buildHeadlessLaunchArgs(
    HeadlessLaunchContext context,
  ) => [
    CliLaunchArgContribution(
      key: 'script-path',
      phase: LaunchArgPhase.command,
      args: [scriptPath],
    ),
    if (!context.promptViaStdin)
      CliLaunchArgContribution(
        key: 'prompt',
        phase: LaunchArgPhase.prompt,
        args: [context.prompt],
      ),
  ];

  @override
  List<HeadlessConfigFile> configFiles(HeadlessLaunchContext ctx) => const [];

  @override
  String extractText(ProcessResult result) {
    final decoded = jsonDecode(result.stdout as String);
    return (decoded as Map<String, Object?>)['result']! as String;
  }

  @override
  String? streamResultText(String line) {
    final decoded = jsonDecode(line);
    if (decoded is Map<String, Object?> && decoded['type'] == 'result') {
      return decoded['result']! as String;
    }
    return null;
  }

  @override
  Future<HeadlessProvisionResult> provision(HeadlessLaunchContext ctx) async =>
      const HeadlessProvisionResult();
}
