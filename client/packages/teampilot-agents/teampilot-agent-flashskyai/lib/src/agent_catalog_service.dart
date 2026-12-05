import 'package:flutter/foundation.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';




/// Built-in `--agent` ids (subset of `flashskyai agents` / CLI presets).
@immutable
class FlashskyaiBuiltinAgentEntry {
  const FlashskyaiBuiltinAgentEntry({
    required this.id,
    required this.modelHintEn,
    required this.modelHintZh,
  });

  final String id;
  final String modelHintEn;
  final String modelHintZh;
}

/// Built-in presets and dropdown helpers for member `--agent` selection.
abstract final class FlashskyaiAgentCatalog {
  FlashskyaiAgentCatalog._();

  /// Dropdown sentinel: clear `--agent`.
  static const noneDropdownValue = '__fsk_agent_none__';

  /// Dropdown sentinel: free-text `--agent` id.
  static const customDropdownValue = '__fsk_agent_custom__';

  static const List<FlashskyaiBuiltinAgentEntry> builtIns = [
    FlashskyaiBuiltinAgentEntry(
      id: 'flashskyai-code-guide',
      modelHintEn: 'haiku',
      modelHintZh: 'haiku',
    ),
    FlashskyaiBuiltinAgentEntry(
      id: 'general-purpose',
      modelHintEn: 'inherit',
      modelHintZh: 'inherit',
    ),
    FlashskyaiBuiltinAgentEntry(
      id: 'statusline-setup',
      modelHintEn: 'sonnet',
      modelHintZh: 'sonnet',
    ),
  ];

  static FlashskyaiBuiltinAgentEntry? tryParseBuiltinId(String id) {
    for (final e in builtIns) {
      if (e.id == id) return e;
    }
    return null;
  }

  static bool isKnownAgentId(
    String id, {
    List<String> userAgentIds = const [],
  }) {
    if (tryParseBuiltinId(id) != null) return true;
    return userAgentIds.contains(id);
  }

  static List<String> dropdownValues({List<String> userAgentIds = const []}) =>
      [
        noneDropdownValue,
        ...builtIns.map((e) => e.id),
        ...userAgentIds,
        customDropdownValue,
      ];

  static String activeDropdownValue(
    String agent, {
    List<String> userAgentIds = const [],
  }) {
    final t = agent.trim();
    if (t.isEmpty) return noneDropdownValue;
    if (tryParseBuiltinId(t) != null) return t;
    if (userAgentIds.contains(t)) return t;
    return customDropdownValue;
  }
}

/// Lists user-defined agent ids from `config-profiles/flashskyai/agents/*.md`.
class FlashskyaiAgentCatalogService {
  FlashskyaiAgentCatalogService({
    required this.storage,
    this.environment = const AgentHostEnvironment.standard(),
  });

  final AgentHostEnvironment environment;

  /// Home control-plane storage backing the agent catalog directory.
  final AgentHomeStorage storage;

  /// Agent id from `image-analyzer.md` → `image-analyzer`.
  static String? agentIdFromMdFilename(String filename) {
    if (!filename.endsWith('.md')) return null;
    final id = filename.substring(0, filename.length - 3).trim();
    if (id.isEmpty || id.startsWith('.')) return null;
    return id;
  }

  Future<List<String>> listUserAgentIds() async {
    final snap = RuntimeLayout(
      teampilotRoot: storage.rootPath,
      fs: storage.fs,
    );
    final agentsDir = storage.fs.pathContext.join(
      snap.appToolRoot('flashskyai'),
      'agents',
    );
    return _listWithFs(storage.fs, agentsDir);
  }

  Future<List<String>> _listWithFs(AgentWritableFileSystem fs, String agentsDir) async {
    try {
      if (!(await fs.stat(agentsDir)).isDirectory) return const [];
      final ids = <String>[];
      for (final entry in await fs.listDir(agentsDir)) {
        if (entry.isDirectory) continue;
        final id = agentIdFromMdFilename(entry.name);
        if (id != null) ids.add(id);
      }
      ids.sort();
      return ids;
    } on Object catch (error) {
      if (environment.isTransportFailure(error)) rethrow;
      return const [];
    }
  }
}
