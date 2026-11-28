import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;
import 'package:teampilot_agent_qoder/teampilot_agent_qoder.dart';
import 'package:teampilot_common/teampilot_common.dart';

const _configDir = '/tmp/headless-qoder';
const _model = 'glm-5.3';

HeadlessLaunchContext _run({
  String prompt = 'P',
  String model = '',
  String effort = '',
  bool stream = false,
  bool expectJson = false,
  bool promptViaStdin = false,
  LaunchSecurityPolicy securityPolicy = LaunchSecurityPolicy.fullAccess,
}) => HeadlessLaunchContext(
  prompt: prompt,
  model: model,
  effort: effort,
  configDir: _configDir,
  stream: stream,
  expectJson: expectJson,
  promptViaStdin: promptViaStdin,
  securityPolicy: securityPolicy,
);

List<String> _assemble(HeadlessLaunchContext ctx) =>
    const CliLaunchArgAssembler().assembleHeadless(
      _HeadlessQoderDefinition(),
      ctx,
    );

final class _HeadlessQoderDefinition implements kernel.AgentDefinition {
  const _HeadlessQoderDefinition();

  @override
  AgentId get id => const AgentId('qoder');

  @override
  kernel.AgentManifest get manifest => kernel.AgentManifest(
    engineId: 'qoder',
    flavorId: 'test',
    supportedAgentVersions: const {'*'},
    supportedProtocols: const {kernel.AgentProtocol.headless},
    supportedTransports: const {kernel.ExecutionTransport.localPipe},
    compatibleLaunches: {
      kernel.ProtocolTransportPair(
        protocol: kernel.AgentProtocol.headless,
        transport: kernel.ExecutionTransport.localPipe,
      ),
    },
    requiredPorts: const {},
    capabilities: const [],
    metadata: kernel.AgentMetadata(
      displayName: 'Qoder',
      icon: '',
      usageCategory: 'cli',
    ),
  );

  @override
  List<kernel.AgentCapability> get capabilities => const [
    QoderHeadlessCapability(),
    FullAccessOnlyCliLaunchSecurityCapability(),
  ];
}

void main() {
  group('capability shape', () {
    test('headless is supported and parses a result line', () {
      const cap = QoderHeadlessCapability();
      expect(cap.isSupported, isTrue);
      expect(cap.executable, 'qodercli');
      expect(cap.streamResultText('{"type":"result","result":"OK"}'), 'OK');
    });

    test('streams and accepts prompts on stdin', () {
      const cap = QoderHeadlessCapability();
      expect(cap.supportsStreaming, isTrue);
      expect(cap.supportsPromptStdin, isTrue);
      expect(cap.configFiles(_run()), isEmpty);
    });

    test('pins QODER_CONFIG_DIR and exposes token usage', () {
      const cap = QoderHeadlessCapability();
      expect(cap.buildEnvironment(_run()), {
        QoderFlavor.global.configDirEnvKey: _configDir,
        QoderFlavor.global.tokenUsageEnvKey: '1',
      });
    });

    test('CN headless runs qoderclicn and pins QODERCN_CONFIG_DIR', () {
      const cap = QoderHeadlessCapability(flavor: QoderFlavor.cn);
      expect(cap.executable, 'qoderclicn');
      expect(cap.buildEnvironment(_run()), {
        QoderFlavor.cn.configDirEnvKey: _configDir,
        QoderFlavor.cn.tokenUsageEnvKey: '1',
      });
    });
  });

  group('result parsing', () {
    const cap = QoderHeadlessCapability();

    test('ignores non-result and malformed stream lines', () {
      expect(cap.streamResultText('{"type":"assistant"}'), isNull);
      expect(cap.streamResultText('{"type":"result","result":3}'), isNull);
      expect(cap.streamResultText('not json'), isNull);
      expect(cap.streamResultText('{"type":"result","result":"  OK  "}'), 'OK');
    });

    test('unwraps a non-stream JSON envelope', () {
      expect(
        cap.extractText(
          ProcessResult(0, 0, '{"type":"result","result":"Hi"}', ''),
        ),
        'Hi',
      );
    });

    test('falls back to plain stdout and empty output', () {
      expect(cap.extractText(ProcessResult(0, 0, ' plain ', '')), 'plain');
      expect(cap.extractText(ProcessResult(0, 0, '   ', '')), '');
    });
  });

  group('launch args', () {
    test('full access passes -p, the model and the bypass mode', () {
      expect(_assemble(_run(model: _model)), [
        '-p',
        '--model',
        _model,
        '--permission-mode',
        'bypass_permissions',
        'P',
      ]);
      // No model chosen → no flag, so settings.json / the account default wins.
      expect(_assemble(_run()), isNot(contains('--model')));
    });

    test('requesting json selects the non-stream output format', () {
      expect(_assemble(_run(model: _model, expectJson: true)), [
        '-p',
        '--model',
        _model,
        '--permission-mode',
        'bypass_permissions',
        'P',
        '--output-format',
        'json',
      ]);
    });

    test('streaming selects stream-json', () {
      expect(_assemble(_run(model: _model, stream: true)), [
        '-p',
        '--model',
        _model,
        '--permission-mode',
        'bypass_permissions',
        'P',
        '--output-format',
        'stream-json',
      ]);
    });

    test('stdin mode leaves the prompt out of argv', () {
      final args = _assemble(_run(model: _model, promptViaStdin: true));
      expect(args, isNot(contains('P')));
      expect(args.first, '-p');
      expect(args, containsAllInOrder(['--model', _model]));
    });

    test('ask policy falls back to the default permission mode', () {
      // The registry rejects ask for this ACP-only CLI at assembly time, so
      // exercise the contribution directly.
      final args = const QoderHeadlessCapability()
          .buildHeadlessLaunchArgs(
            _run(securityPolicy: LaunchSecurityPolicy.ask),
          )
          .expand((contribution) => contribution.args)
          .toList();
      expect(args, ['-p', '--permission-mode', 'default', 'P']);
    });
  });
}
