import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_cursor/teampilot_agent_cursor.dart';

import 'support/kernel_agent_definition.dart';

HeadlessLaunchContext _ctx({String effort = '', String model = 'm'}) =>
    HeadlessLaunchContext(
      prompt: 'P',
      model: model,
      effort: effort,
      configDir: '/tmp/c',
    );

void main() {
  test('cursor: -p prompt without --model + isolated home env', () {
    const cap = CursorHeadlessCapability();
    final run = _ctx();
    final args = const CliLaunchArgAssembler().assembleHeadless(
      kernelDefinitionOf(CursorCliTool(), additionalCapabilities: [cap]),
      run,
    );
    expect(args, containsAllInOrder(['-p', 'P']));
    expect(args, isNot(contains('--model')));
    final env = cap.buildEnvironment(run);
    expect(
      env['CURSOR_CONFIG_DIR'],
      p.join('/tmp/c', CursorHomeLayout.cursorDirName),
    );
    expect(env['HOME'], '/tmp/c');
    expect(env['USERPROFILE'], '/tmp/c');
    // POSIX-style temp dir → XDG anchor pinned (deterministic on any host).
    expect(env['XDG_CONFIG_HOME'], '/tmp/c/.config');
    expect(env.containsKey('APPDATA'), isFalse);
    expect(
      env[CursorLaunchEnvironment.credentialStoreEnvKey],
      CursorLaunchEnvironment.credentialStoreFile,
    );
  });

  test('cursor: promptViaStdin omits the argv prompt', () {
    const cap = CursorHeadlessCapability();
    final args = const CliLaunchArgAssembler().assembleHeadless(
      kernelDefinitionOf(CursorCliTool(), additionalCapabilities: [cap]),
      HeadlessLaunchContext(
        prompt: 'P',
        model: 'm',
        effort: '',
        configDir: '/tmp/c',
        promptViaStdin: true,
      ),
    );
    expect(cap.supportsPromptStdin, isTrue);
    expect(args.contains('P'), isFalse);
  });
}
