import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// codex：`~/.codex/hooks.json`（顶层允许 `description`）。
class CodexHooksJsonDialect implements HookJsonDialect {
  const CodexHooksJsonDialect();

  @override
  List<RawHookEntry> parseJson(String jsonText, List<String> warnings) =>
      HookGroupedJsonParser.parse(
        jsonText,
        warnings,
        allowedTopLevelKeys: const {'description'},
      );
}
