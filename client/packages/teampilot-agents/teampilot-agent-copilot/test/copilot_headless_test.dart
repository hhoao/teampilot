import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_copilot/src/capabilities/headless.dart';
import 'package:teampilot_common/agent_id.dart';

const _configDir = '/runtime/copilot';

HeadlessLaunchContext _run({
  String prompt = 'P',
  String model = '',
  String effort = '',
  bool promptViaStdin = false,
  LaunchSecurityPolicy securityPolicy = LaunchSecurityPolicy.ask,
  AppProviderConfig? provider,
}) => HeadlessLaunchContext(
  prompt: prompt,
  model: model,
  effort: effort,
  configDir: _configDir,
  promptViaStdin: promptViaStdin,
  securityPolicy: securityPolicy,
  provider: provider,
);

List<String> _args(HeadlessLaunchContext ctx) =>
    const CopilotHeadlessCapability()
        .buildHeadlessLaunchArgs(ctx)
        .expand((contribution) => contribution.args)
        .toList();

void main() {
  test('headless pins COPILOT_HOME and does not stream', () {
    const cap = CopilotHeadlessCapability();
    expect(cap.isSupported, isTrue);
    expect(cap.executable, 'copilot');
    expect(cap.supportsStreaming, isFalse);
    expect(cap.supportsPromptStdin, isTrue);
    expect(cap.streamResultText('{"text":"x"}'), isNull);
    expect(cap.configFiles(_run()), isEmpty);
    expect(cap.buildEnvironment(_run()), {
      'COPILOT_HOME': _configDir,
      'COPILOT_HOOK_ALLOW_LOCALHOST': '1',
    });
    expect(cap.extractText(ProcessResult(0, 0, '  hello \n', '')), 'hello');
  });

  test('ask policy passes model, effort, and prompt without --allow-all', () {
    expect(
      _args(_run(model: 'gpt-5.3-codex', effort: 'high')),
      containsAllInOrder([
        '-p',
        '--model',
        'gpt-5.3-codex',
        '--effort',
        'high',
        'P',
      ]),
    );
    expect(_args(_run()), isNot(contains('--allow-all')));
    expect(_args(_run(effort: 'turbo')), isNot(contains('--effort')));
  });

  test('full access adds --allow-all and stdin omits the prompt arg', () {
    final full = _args(
      _run(securityPolicy: LaunchSecurityPolicy.fullAccess, model: 'auto'),
    );
    expect(full, contains('--allow-all'));
    expect(full, contains('P'));
    final stdin = _args(_run(promptViaStdin: true, model: 'auto'));
    expect(stdin, isNot(contains('P')));
    expect(stdin, contains('-p'));
  });

  test('BYOK rewrites the model flag to teampilot/<id>', () {
    const provider = AppProviderConfig(
      id: 'openai-compatible',
      cli: AgentId('copilot'),
      name: 'OpenAI-compatible',
      apiKey: 'secret',
      baseUrl: 'https://api.openai.com/v1',
    );
    expect(
      _args(_run(model: 'gpt-4.1', provider: provider)),
      containsAllInOrder(['--model', 'teampilot/gpt-4.1']),
    );
  });
}
