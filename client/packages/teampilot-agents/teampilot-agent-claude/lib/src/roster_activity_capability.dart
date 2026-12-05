import 'dart:convert';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Reads Claude team roster `members[].isActive` from shared session config,
/// through the host-side [AgentFileSystem] port — no app import.
final class ClaudeRosterActivityCapability implements RosterActivityCapability {
  ClaudeRosterActivityCapability({required this.fs});

  final AgentFileSystem fs;

  String? _cachePath;
  DateTime? _cacheMtime;
  Map<String, bool>? _cacheWorking;

  @override
  String rosterConfigPath({
    required String configDir,
    required String teamName,
  }) {
    final safe = MemberPathCodec.safeSegment(teamName);
    return fs.pathContext.join(configDir, 'teams', safe, 'config.json');
  }

  @override
  Future<Map<String, bool>> readMemberWorking({
    required String configDir,
    required String teamName,
  }) async {
    final path = rosterConfigPath(configDir: configDir, teamName: teamName);
    final stat = await fs.stat(path);
    if (!stat.exists) {
      _clearCache();
      return const {};
    }

    final mtime = stat.mtime;
    if (_cachePath == path &&
        mtime != null &&
        mtime == _cacheMtime &&
        _cacheWorking != null) {
      return _cacheWorking!;
    }

    final raw = await fs.readString(path);
    if (raw == null || raw.trim().isEmpty) {
      _clearCache();
      return const {};
    }

    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      _clearCache();
      return const {};
    }

    final members = decoded['members'];
    if (members is! List) {
      _clearCache();
      return const {};
    }

    final out = <String, bool>{};
    for (final entry in members) {
      if (entry is! Map) continue;
      final name = entry['name']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      // Claude sets isActive=true on turn start and false on Stop; omitted = idle.
      final isActive = entry['isActive'];
      out[name] = isActive == true;
    }
    _cachePath = path;
    _cacheMtime = mtime;
    _cacheWorking = out;
    return out;
  }

  @override
  bool isMemberWorking({
    required String memberId,
    required Map<String, bool> workingByName,
  }) {
    if (!workingByName.containsKey(memberId)) {
      return false;
    }
    return workingByName[memberId] == true;
  }

  void _clearCache() {
    _cachePath = null;
    _cacheMtime = null;
    _cacheWorking = null;
  }
}
