import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_codex/teampilot_agent_codex.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  const writer = CodexHookWriter();
  const ctx = HookRenderContext(
    hooksDir: '/s/hooks',
    runner: null,
    glueBuilder: GlueScriptBuilder(),
  );

  test('shellCommandRequest is supported by codex writer', () {
    expect(writer.supportsEvent(HookEvent.shellCommandRequest), isTrue);
    expect(
      writer.nativeEvent(HookEvent.shellCommandRequest),
      'ShellCommandRequest',
    );
    expect(writer.supportsEvent(HookEvent.preToolUse), isTrue);
  });

  test('renders TOML fragment with [[hooks.Event]] and glue script', () {
    final entry = HookEntry(
      id: 'h1',
      source: HookSource.userLibrary,
      event: HookEvent.stop,
      matcher: null,
      action: CommandHookAction.raw('echo done'),
    );
    final result = writer.render(entries: [entry], ctx: ctx);
    expect(result.warnings, isEmpty);
    final toml = result.configFragments['config.toml']! as String;
    expect(toml, contains('[[hooks.Stop]]'));
    expect(toml, contains('type = "command"'));
    expect(toml, contains('/s/hooks/teampilot-hook-h1.sh'));
    expect(
      result.scripts.singleWhere((s) => s.fileName == 'teampilot-hook-h1.sh'),
      isNotNull,
    );
  });

  test('policy deny injects decision JSON into glue', () {
    final entry = HookEntry(
      id: 'h1',
      source: HookSource.userLibrary,
      event: HookEvent.preToolUse,
      policy: HookPolicy.deny,
      action: CommandHookAction.raw('echo hi'),
    );
    final result = writer.render(entries: [entry], ctx: ctx);
    final glue = result.scripts.single;
    expect(glue.content, contains('"permissionDecision":"deny"'));
  });

  test('managed script missing data yields warning and no fragment', () {
    final entry = HookEntry(
      id: 'h1',
      source: HookSource.userLibrary,
      event: HookEvent.stop,
      action: CommandHookAction.script(
        fileName: 'hook.sh',
        scriptContent: null,
      ),
    );
    final result = writer.render(entries: [entry], ctx: ctx);
    expect(result.warnings, contains('hook_script_missing_h1'));
    expect(result.configFragments['config.toml'], isNull);
    expect(result.scripts, isEmpty);
  });

  test('empty entries render nothing', () {
    final result = writer.render(entries: const [], ctx: ctx);
    expect(result.configFragments, isEmpty);
    expect(result.scripts, isEmpty);
    expect(result.warnings, isEmpty);
  });

  test('matcher is rendered into the TOML fragment', () {
    final entry = HookEntry(
      id: 'h1',
      source: HookSource.userLibrary,
      event: HookEvent.preToolUse,
      matcher: 'Bash|Read',
      action: CommandHookAction.raw('echo hi'),
    );
    final result = writer.render(entries: [entry], ctx: ctx);
    final toml = result.configFragments['config.toml']! as String;
    expect(toml, contains('matcher = "Bash|Read"'));
    expect(toml, contains('[[hooks.PreToolUse]]'));
  });

  test('all-failed render keeps warnings without fragment', () {
    final entry = HookEntry(
      id: 'h1',
      source: HookSource.userLibrary,
      event: HookEvent.stop,
      action: CommandHookAction.script(
        fileName: 'hook.sh',
        scriptContent: null,
      ),
    );
    final result = writer.render(entries: [entry], ctx: ctx);
    expect(result.warnings, contains('hook_script_missing_h1'));
    expect(result.configFragments, isEmpty);
    expect(result.scripts, isEmpty);
  });
}
