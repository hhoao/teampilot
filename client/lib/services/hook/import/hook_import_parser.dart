import 'package:teampilot_common/teampilot_common.dart';

import '../../../models/hook_definition.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../cli/agent_capability_catalog.dart';
import '../../io/filesystem.dart';
import 'hook_script_extractor.dart';

/// 一条可导入的 hook（预览与落库共用）。
class HookImportDraft {
  const HookImportDraft({
    required this.definition,
    this.nativeEvent,
    this.scriptFileName,
    this.scriptContent,
    this.unsupportedFields = const [],
    this.warnings = const [],
  });

  final HookDefinition definition;

  /// 原生事件名（如 `Stop`），预览标题展示用；null 时退回归一化事件名。
  final String? nativeEvent;

  /// ScriptCopy 时需写入库的脚本文件名（`hooks/{id}/{fileName}`）。
  final String? scriptFileName;
  final String? scriptContent;

  /// 导入后不生效的字段名（预览标注）。
  final List<String> unsupportedFields;
  final List<String> warnings;
}

class HookImportResult {
  const HookImportResult({this.drafts = const [], this.warnings = const []});

  final List<HookImportDraft> drafts;
  final List<String> warnings;
}

/// 通用解析入口：CLI 选择 + JSON 文本 → 归一化 drafts。
class HookImportParser {
  HookImportParser({
    required Filesystem fs,
    required String teampilotRoot,
    String? homeDir,
    required AgentCapabilityCatalog catalog,
  }) : _fs = fs,
       _teampilotRoot = teampilotRoot,
       _homeDir = homeDir,
       _catalog = catalog;

  final Filesystem _fs;
  final String _teampilotRoot;
  final String? _homeDir;
  final AgentCapabilityCatalog _catalog;

  Iterable<AgentId> get supportedCliIds => _catalog
      .withCapability<HookImportCapability>()
      .map((definition) => definition.id);

  Future<HookImportResult> parseJson({
    required AgentId cli,
    required String jsonText,
  }) async {
    final capability = _catalog.capability<HookImportCapability>(cli);
    if (capability == null) {
      return HookImportResult(
        warnings: ['hook_import_cli_unsupported_${cli.value}'],
      );
    }
    final warnings = <String>[];
    final List<RawHookEntry> raw;
    try {
      raw = capability.dialect.parseJson(jsonText, warnings);
    } on FormatException catch (e) {
      warnings.add('hook_import_invalid_json: ${e.message}');
      return HookImportResult(warnings: warnings);
    }

    final extractor = HookScriptExtractor(fs: _fs, homeDir: _homeDir);
    final drafts = <HookImportDraft>[];
    for (final entry in raw) {
      final event = capability.hookSupport.eventForNativeName(
        entry.nativeEvent,
      );
      if (event == null) {
        warnings.add('hook_import_event_unsupported_${entry.nativeEvent}');
        continue;
      }
      final id = hookImportId(event, entry);
      final HookDefinition definition;
      String? scriptFileName;
      String? scriptContent;
      if (entry.type == 'http') {
        definition = HookDefinition(
          id: id,
          name: event.name,
          event: event,
          matcher: entry.matcher,
          action: HttpHookAction(url: entry.url!, headers: entry.headers),
          timeoutSec: entry.timeoutSec,
          native: entry.native.isEmpty ? null : entry.native,
        );
      } else {
        final command = entry.command!;
        final extraction = await extractor.extract(command);
        switch (extraction) {
          case ScriptCopy copy:
            scriptFileName = copy.fileName;
            scriptContent = copy.content;
            definition = HookDefinition(
              id: id,
              name: event.name,
              event: event,
              matcher: entry.matcher,
              action: CommandHookAction.raw(
                '${copy.interpreter} '
                '"${_quotePath('$_teampilotRoot/hooks/$id/${copy.fileName}')}"',
              ),
              timeoutSec: entry.timeoutSec,
              native: entry.native.isEmpty ? null : entry.native,
            );
          case RawCommand():
            definition = HookDefinition(
              id: id,
              name: event.name,
              event: event,
              matcher: entry.matcher,
              action: CommandHookAction.raw(command),
              timeoutSec: entry.timeoutSec,
              native: entry.native.isEmpty ? null : entry.native,
            );
        }
      }
      drafts.add(
        HookImportDraft(
          definition: definition,
          nativeEvent: entry.nativeEvent,
          scriptFileName: scriptFileName,
          scriptContent: scriptContent,
          unsupportedFields: entry.unsupportedFields,
          warnings: entry.warnings,
        ),
      );
    }
    return HookImportResult(drafts: drafts, warnings: warnings);
  }
}

/// 确定性 id：`import-<fnv1a 64 位哈希十六进制前 12 位>`。
/// 同一条目重复导入 → 同 id → upsert 覆盖（幂等）。
String hookImportId(HookEvent event, RawHookEntry entry) {
  final key =
      '${event.name}|${entry.matcher ?? ''}|${entry.command ?? entry.url ?? ''}';
  return 'import-${_fnv1aHex(key).substring(0, 12)}';
}

String _fnv1aHex(String input) {
  var hash = 0xcbf29ce484222325;
  for (final codeUnit in input.codeUnits) {
    hash ^= codeUnit;
    hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
  }
  return (hash & 0xFFFFFFFFFFFF).toRadixString(16).padLeft(12, '0');
}

/// shell 双引号上下文内转义路径内容（`\` 与 `"` 反斜杠转义）。
/// 调用方负责包裹外层双引号。macOS 的 Application Support 路径含空格，
/// 裸拼接会在 CLI 运行时被拆词，因此重写命令中的路径必须整体加引号。
String _quotePath(String path) =>
    path.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
