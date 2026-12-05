import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_grok/teampilot_agent_grok.dart';

import 'support/launch_test_support.dart';

const _configDir = '/runtime/grok';

HeadlessLaunchContext _run({
  String prompt = 'P',
  String model = '',
  String effort = '',
  bool stream = false,
  bool expectJson = false,
  LaunchSecurityPolicy securityPolicy = LaunchSecurityPolicy.fullAccess,
}) => HeadlessLaunchContext(
  prompt: prompt,
  model: model,
  effort: effort,
  configDir: _configDir,
  stream: stream,
  expectJson: expectJson,
  securityPolicy: securityPolicy,
);

List<String> _assemble(HeadlessLaunchContext ctx) =>
    const CliLaunchArgAssembler().assembleHeadless(
      kernelDefinitionOf(GrokCliTool()),
      ctx,
    );

void main() {
  group('capability shape', () {
    test('headless is supported and pins GROK_HOME', () {
      const cap = GrokHeadlessCapability();
      expect(cap.isSupported, isTrue);
      expect(cap.executable, 'grok');
      expect(cap.supportsStreaming, isTrue);
      expect(cap.supportsPromptStdin, isFalse);
      expect(cap.configFiles(_run()), isEmpty);
      expect(cap.buildEnvironment(_run()), {
        GrokConstants.homeEnvKey: _configDir,
        'GROK_DISABLE_AUTOUPDATER': '1',
      });
    });
  });

  group('result parsing', () {
    const cap = GrokHeadlessCapability();

    test('unwraps the single json object text field', () {
      expect(
        cap.extractText(
          ProcessResult(0, 0, '{"text":"  Hi  ","stopReason":"end_turn"}', ''),
        ),
        'Hi',
      );
    });

    test('joins streaming text events when end carries no text', () {
      const raw =
          '{"type":"thought","data":"hmm"}\n'
          '{"type":"text","data":"Hel"}\n'
          '{"type":"text","data":"lo"}\n'
          '{"type":"end","stopReason":"end_turn"}\n';
      expect(cap.extractText(ProcessResult(0, 0, raw, '')), 'Hello');
    });

    test('falls back to plain stdout and empty output', () {
      expect(cap.extractText(ProcessResult(0, 0, ' plain ', '')), 'plain');
      expect(cap.extractText(ProcessResult(0, 0, '   ', '')), '');
    });
  });

  group('launch args', () {
    test('full access passes model, always-approve and the prompt', () {
      final args = _assemble(_run(model: 'grok-4.6'));
      expect(args, containsAllInOrder(['--model', 'grok-4.6']));
      expect(args, contains('--always-approve'));
      expect(args, containsAllInOrder(['-p', 'P']));
      expect(args, isNot(contains('--permission-mode')));
    });

    test('requesting json selects the json output format', () {
      final args = _assemble(_run(model: 'grok-4.6', expectJson: true));
      expect(args, containsAllInOrder(['--output-format', 'json']));
    });

    test('streaming selects streaming-json', () {
      final args = _assemble(_run(model: 'grok-4.6', stream: true));
      expect(args, containsAllInOrder(['--output-format', 'streaming-json']));
    });

    test('effort and resume are forwarded', () {
      final args = const GrokHeadlessCapability()
          .buildHeadlessLaunchArgs(_run(effort: 'high', model: 'grok-4.6'))
          .expand((contribution) => contribution.args)
          .toList();
      expect(args, containsAllInOrder(['--reasoning-effort', 'high']));
    });

    test('ask policy falls back to the default permission mode', () {
      final args = const GrokHeadlessCapability()
          .buildHeadlessLaunchArgs(
            _run(securityPolicy: LaunchSecurityPolicy.ask),
          )
          .expand((contribution) => contribution.args)
          .toList();
      expect(args, containsAllInOrder(['--permission-mode', 'default']));
      expect(args, isNot(contains('--always-approve')));
    });
  });
}
