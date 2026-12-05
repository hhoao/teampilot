import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_codex/teampilot_agent_codex.dart';

import 'support/kernel_agent_definition.dart';

HeadlessLaunchContext _ctx({String effort = '', String model = 'm'}) =>
    HeadlessLaunchContext(
      prompt: 'P',
      model: model,
      effort: effort,
      configDir: '/tmp/c',
    );

void main() {
  test('codex: exec + model + effort override + CODEX_HOME', () {
    const cap = CodexHeadlessCapability();
    expect(cap.isSupported, isTrue);
    final run = _ctx(effort: 'high');
    final args = const CliLaunchArgAssembler().assembleHeadless(
      kernelDefinitionOf(CodexCliTool(headless: cap)),
      run,
    );
    expect(args.first, 'exec');
    expect(args, containsAllInOrder(['--model', 'm']));
    expect(args, containsAllInOrder(['-c', 'model_reasoning_effort=high']));
    expect(args.last, 'P');
    expect(cap.buildEnvironment(run)['CODEX_HOME'], '/tmp/c');
    expect(cap.extractText(ProcessResult(0, 0, ' out ', '')), 'out');
  });

  test('codex: promptViaStdin passes - as the prompt positional', () {
    const cap = CodexHeadlessCapability();
    final args = const CliLaunchArgAssembler().assembleHeadless(
      kernelDefinitionOf(CodexCliTool(headless: cap)),
      HeadlessLaunchContext(
        prompt: 'P',
        model: 'm',
        effort: '',
        configDir: '/tmp/c',
        promptViaStdin: true,
      ),
    );
    expect(cap.supportsPromptStdin, isTrue);
    expect(args.last, '-');
    expect(args.contains('P'), isFalse);
  });
}
