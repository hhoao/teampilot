import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'hook_support.dart';

/// Renders `$COPILOT_HOME/hooks/teampilot.json` in Copilot's version-1 format.
///
/// Each event value is a flat list of command or http hooks. Policy stdout
/// matches the native event: `preToolUse` uses `permissionDecision`,
/// `permissionRequest` uses `behavior`.
final class CopilotHookWriter
    with BusProtocolHookDefaults
    implements HookCapability {
  const CopilotHookWriter({this.denyReason = 'TeamPilot hook policy'});

  final String denyReason;

  static const fragmentFileName = 'hooks/teampilot.json';

  @override
  String? nativeEvent(HookEvent event) =>
      copilotHookSupport.support(event).nativeEvent;

  @override
  bool get supportsMatcher => true;

  @override
  bool get supportsHttp => true;

  @override
  bool get supportsPolicy => true;

  @override
  bool supportsEvent(HookEvent event) => nativeEvent(event) != null;

  @override
  HookWriteResult render({
    required List<HookEntry> entries,
    required HookRenderContext ctx,
  }) {
    final hooks = <String, Object?>{};
    final scripts = <GeneratedScript>[];
    final warnings = <String>[];
    final runner = ctx.runner;
    final powershell = runner?.dialect.name == 'powershell';

    for (final entry in entries) {
      final native = nativeEvent(entry.event);
      if (native == null) {
        warnings.add('hook_unsupported_event_${entry.id}_${entry.event.name}');
        continue;
      }
      if (entry.policy != HookPolicy.none && !entry.event.isIntercepting) {
        warnings.add('hook_policy_ignored_${entry.id}_${entry.event.name}');
      }
      final decisionJson = _policyStdout(entry);
      final hooksList = List<Object?>.from(
        (hooks[native] as List?) ?? const [],
      );
      final matcher = entry.matcher?.trim() ?? '';

      switch (entry.action) {
        case NativePluginHookAction _:
          warnings.add('hook_native_plugin_unsupported_${entry.id}');
          continue;
        case HttpHookAction http:
          hooksList.add({
            'type': 'http',
            'url': http.url,
            if (http.headers.isNotEmpty) 'headers': http.headers,
            if (matcher.isNotEmpty) 'matcher': matcher,
            if (entry.timeout != null) 'timeoutSec': entry.timeout!.inSeconds,
          });
        case CommandHookAction command:
          final script = _scriptCommand(
            command,
            entry,
            ctx,
            scripts,
            decisionJson,
          );
          if (script == null) {
            warnings.add('hook_script_missing_${entry.id}');
            continue;
          }
          hooksList.add({
            'type': 'command',
            if (powershell) 'powershell': script else 'bash': script,
            if (matcher.isNotEmpty) 'matcher': matcher,
            'timeoutSec': entry.timeout?.inSeconds ?? 30,
          });
      }
      hooks[native] = hooksList;
    }

    return HookWriteResult(
      configFragments: {
        fragmentFileName: {'version': 1, 'hooks': hooks},
      },
      scripts: scripts,
      warnings: warnings,
    );
  }

  String? _policyStdout(HookEntry entry) {
    if (entry.policy == HookPolicy.none || !entry.event.isIntercepting) {
      return null;
    }
    final allow = entry.policy == HookPolicy.allow;
    if (entry.event == HookEvent.permissionRequest) {
      return allow
          ? '{"behavior":"allow"}'
          : '{"behavior":"deny","message":"$denyReason"}';
    }
    return allow
        ? '{"permissionDecision":"allow"}'
        : '{"permissionDecision":"deny","permissionDecisionReason":"$denyReason"}';
  }

  String? _scriptCommand(
    CommandHookAction command,
    HookEntry entry,
    HookRenderContext ctx,
    List<GeneratedScript> scripts,
    String? decisionJson,
  ) {
    final runner = ctx.runner;
    if (entry.scriptFileName != null &&
        command.command != null &&
        decisionJson == null) {
      return command.command;
    }
    final inner = _innerCommand(command, entry.id, ctx, scripts);
    if (inner == null) return null;
    if (decisionJson == null && command.command != null) return command.command;
    final glue = ctx.glueBuilder.build(
      policy: entry.policy,
      innerCommand: inner,
      decisionJson: decisionJson,
      timeout: entry.timeout,
      env: entry.env,
      blockOnDecision: entry.blockOnDecision,
      dialect: runner?.dialect.name == 'powershell' ? 'powershell' : 'bash',
    );
    final scriptFileName =
        'teampilot-hook-${entry.id}${runner?.dialect.scriptExtension ?? '.sh'}';
    scripts.add(GeneratedScript(fileName: scriptFileName, content: glue));
    return runner == null
        ? '${ctx.hooksDir}/$scriptFileName'
        : runner.commandStringForScriptFile('${ctx.hooksDir}/$scriptFileName');
  }

  String? _innerCommand(
    CommandHookAction command,
    String id,
    HookRenderContext ctx,
    List<GeneratedScript> scripts,
  ) {
    if (command.command != null) return command.command;
    final fileName = command.fileName;
    final content = command.scriptContent;
    if (fileName == null || content == null) return null;
    final scriptFileName = '$id/$fileName';
    scripts.add(GeneratedScript(fileName: scriptFileName, content: content));
    final path = '${ctx.hooksDir}/$scriptFileName';
    return ctx.runner?.commandStringForScriptFile(path) ?? path;
  }
}
