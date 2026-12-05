import 'dart:convert';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    hide AgentFileSystem, AgentFileStat;

final class QoderAcpContentRouter implements AcpContentRouter {
  QoderAcpContentRouter({
    required AgentFileSystem fs,
    required String sessionToolDir,
    required String sessionId,
    required String workingDirectory,
  }) : _fs = fs,
       _sessionToolDir = sessionToolDir,
       _sessionId = sessionId;

  final AgentFileSystem _fs;
  final String _sessionToolDir;
  final String _sessionId;

  final _recordingTails = <String, _JsonlTail>{};
  final _turns = <String, _RecordedTurn>{};
  final _toolOwners = <String, _RecordedTurn>{};
  final _childToolIds = <String>{};
  final _toolSnapshots = <String, ToolCallSnapshot>{};
  final _agentByToolCall = <String, String>{};
  final _toolCallByAgent = <String, String>{};
  final _agentLabels = <String, String>{};
  final _agentTasks = <String, String>{};
  final _agentTerminal = <String, bool>{};
  final _foregroundAgents = <String>{};
  final _backgroundAgents = <String>{};
  final _subagentLoops = <String, int>{};
  final _announcedAgents = <String, bool>{};
  final _pendingText = <_PendingText>[];
  final _parentText = <String, String>{};
  final _parentMatchOffsets = <String, int>{};
  _JsonlTail? _parentTail;
  String? _parentPath;
  String? _subagentsDir;
  DateTime? _lastMetadataRefresh;
  DateTime? _lastRecordingRefresh;
  bool _recordingAvailable = false;
  bool _closed = false;

  @override
  Future<void> start() async {
    await _refreshRecording();
    await _refreshMetadata();
    for (final agentId in _agentByToolCall.values) {
      _announcedAgents[agentId] = _agentTerminal[agentId] == true;
    }
    final path = await _locateParentTranscript();
    if (path != null) {
      final tail = _JsonlTail();
      await tail.seekToEnd(_fs, path);
      _parentTail = tail;
    }
  }

  @override
  Future<List<AgentEvent>> route(AgentEvent event) async {
    if (_closed) return [event];
    final isTool =
        event is ToolStarted || event is ToolUpdated || event is ToolCompleted;
    final now = DateTime.now();
    if (isTool ||
        _hasActiveBackgroundAgent ||
        _lastRecordingRefresh == null ||
        now.difference(_lastRecordingRefresh!) >=
            const Duration(milliseconds: 100)) {
      await _refreshRecording();
    }
    final tool = _eventTool(event);
    if (isTool &&
        tool != null &&
        _toolOwners[tool.id] == null &&
        _recordingAvailable) {
      for (var attempt = 0; attempt < 3; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await _refreshRecording();
        if (_toolOwners[tool.id] != null) break;
      }
    }
    if (isTool ||
        _lastMetadataRefresh == null ||
        now.difference(_lastMetadataRefresh!) >=
            const Duration(milliseconds: 250)) {
      await _refreshMetadata();
    }

    final output = <AgentEvent>[];
    if (event is TurnStarted) {
      _foregroundAgents.clear();
      _pendingText.clear();
      _parentText.clear();
      _parentMatchOffsets.clear();
    }
    if (event is ToolStarted) {
      _rememberTool(event.tool);
    } else if (event is ToolUpdated) {
      _rememberTool(event.tool);
    } else if (event is ToolCompleted) {
      final previous = _toolSnapshots[event.toolCallId];
      if (event.snapshot != null) _rememberTool(event.snapshot!);
      _completeTool(event.toolCallId, previous);
    }

    final terminal =
        event is TurnCompleted || event is TurnCancelled || event is TurnFailed;
    if (event is TextDelta || event is ReasoningDelta) {
      final owner = _textOwner;
      if (owner == _TextOwner.parent) {
        output.addAll(await _flushPendingText(force: false));
        output.add(event);
      } else if (owner == _TextOwner.child) {
        output.addAll(await _flushPendingText(force: false));
      } else {
        final thought = event is ReasoningDelta;
        final text = event is TextDelta
            ? event.text
            : (event as ReasoningDelta).text;
        _pendingText.add(_PendingText(text: text, thought: thought));
      }
    } else {
      output.addAll(await _flushPendingText(force: terminal));
      final tool = _eventTool(event);
      if (tool == null || !_isChildTool(tool.id)) output.add(event);
      output.addAll(_lifecycleEvents());
    }

    if (terminal) {
      output.addAll(_lifecycleEvents());
      _foregroundAgents.clear();
      _parentText.clear();
      _parentMatchOffsets.clear();
    }
    return output;
  }

  @override
  Future<void> close() async {
    _closed = true;
    _pendingText.clear();
  }

  ToolCallSnapshot? _eventTool(AgentEvent event) => switch (event) {
    ToolStarted(:final tool) => tool,
    ToolUpdated(:final tool) => tool,
    ToolCompleted(:final toolCallId) => _toolSnapshots[toolCallId],
    _ => null,
  };

  void _rememberTool(ToolCallSnapshot tool) {
    _toolSnapshots[tool.id] = tool;
    final owner = _toolOwners[tool.id];
    if (owner?.isSubagent == true || !_isAgentTool(tool.name)) return;
    final background =
        _isBackground(tool) || _backgroundAgents.contains(tool.id);
    if (background) {
      _backgroundAgents.add(tool.id);
      _foregroundAgents.remove(tool.id);
    } else if (tool.status == ToolCallStatus.pending ||
        tool.status == ToolCallStatus.running) {
      _foregroundAgents.add(tool.id);
    }
  }

  void _completeTool(String id, ToolCallSnapshot? previous) {
    final tool = _toolSnapshots[id] ?? previous;
    if (tool != null &&
        !_isChildTool(id) &&
        _isAgentTool(tool.name) &&
        !_backgroundAgents.contains(id)) {
      _foregroundAgents.remove(id);
    }
  }

  bool _isAgentTool(String name) => name.toLowerCase() == 'agent';

  bool _isBackground(ToolCallSnapshot tool) {
    for (final raw in [tool.inputText, tool.outputText]) {
      final value = _decodeMap(raw);
      if (value == null) continue;
      if (value['run_in_background'] == true ||
          value['background'] == true ||
          value['isBackground'] == true) {
        return true;
      }
    }
    return false;
  }

  bool _isChildTool(String id) =>
      _childToolIds.contains(id) || _toolOwners[id]?.isSubagent == true;

  bool get _hasActiveBackgroundAgent => _backgroundAgents.any((toolCallId) {
    final agentId = _agentByToolCall[toolCallId];
    return agentId == null || _agentTerminal[agentId] != true;
  });

  _TextOwner get _textOwner {
    if (_foregroundAgents.length == 1) return _TextOwner.child;
    if (_foregroundAgents.length > 1) return _TextOwner.ambiguous;
    if (_hasActiveBackgroundAgent &&
        _subagentLoops.values.any((count) => count > 0)) {
      return _TextOwner.ambiguous;
    }
    return _TextOwner.parent;
  }

  Future<List<AgentEvent>> _flushPendingText({required bool force}) async {
    if (_pendingText.isEmpty) return const [];
    if (force) {
      for (var attempt = 0; attempt < 3; attempt++) {
        await _refreshParentTranscript();
        if (_pendingText.every(_parentContains)) break;
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    }
    await _refreshParentTranscript();
    final output = <AgentEvent>[];
    final kept = <_PendingText>[];
    for (final pending in _pendingText) {
      final matched = pending.text.isEmpty || _takeParentMatch(pending);
      if (matched) {
        output.add(
          pending.thought
              ? ReasoningDelta(pending.text)
              : TextDelta(pending.text),
        );
      } else if (!force) {
        kept.add(pending);
      }
    }
    _pendingText
      ..clear()
      ..addAll(kept);
    return output;
  }

  bool _parentContains(_PendingText pending) =>
      pending.text.isEmpty || _findParentMatch(pending) != null;

  bool _takeParentMatch(_PendingText pending) {
    final match = _findParentMatch(pending);
    if (match == null) return false;
    _parentMatchOffsets[match.key] = match.index + pending.text.length;
    return true;
  }

  ({String key, int index})? _findParentMatch(_PendingText pending) {
    final suffix = pending.thought ? ':thinking' : ':text';
    for (final entry in _parentText.entries) {
      if (!entry.key.endsWith(suffix)) continue;
      final index = entry.value.indexOf(
        pending.text,
        _parentMatchOffsets[entry.key] ?? 0,
      );
      if (index >= 0) return (key: entry.key, index: index);
    }
    return null;
  }

  List<AgentEvent> _lifecycleEvents() {
    final output = <AgentEvent>[];
    for (final entry in _agentByToolCall.entries) {
      final agentId = entry.value;
      final terminal = _agentTerminal[agentId] == true;
      if (_announcedAgents[agentId] == terminal) continue;
      _announcedAgents[agentId] = terminal;
      output.add(
        ClientNotification(
          method: 'session/update',
          params: {
            'sessionUpdate': terminal
                ? 'subagent_state_update'
                : 'subagent_spawned',
            'subagentSessionId': agentId,
            'parentToolCallId': entry.key,
            if (_agentLabels[agentId] case final name?) 'name': name,
            if (_agentTasks[agentId] case final task?) 'task': task,
            if (terminal) 'state': 'completed',
          },
        ),
      );
    }
    return output;
  }

  Future<void> _refreshRecording() async {
    _lastRecordingRefresh = DateTime.now();
    final segments = await _findRecordingSegments();
    _recordingAvailable = segments.isNotEmpty;
    for (final path in segments) {
      final tail = _recordingTails.putIfAbsent(path, () => _JsonlTail());
      await tail.refresh(_fs, path, _consumeRecording);
    }
  }

  Future<List<String>> _findRecordingSegments() async {
    final sessions = _fs.pathContext.join(_sessionToolDir, 'logs', 'sessions');
    final List<AgentDirEntry> buckets;
    try {
      buckets = await _fs.listDir(sessions);
    } on Object {
      return const [];
    }
    final sessionDir = _fs.pathContext.join(sessions, _sessionId);
    final direct = _fs.pathContext.join(sessionDir, 'segments');
    if (!await _isDirectory(direct)) {
      for (final bucket in buckets) {
        if (!bucket.isDirectory) continue;
        final candidate = _fs.pathContext.join(
          sessions,
          bucket.name,
          _sessionId,
          'segments',
        );
        if (await _isDirectory(candidate)) return _listSegments(candidate);
      }
      return const [];
    }
    return _listSegments(direct);
  }

  Future<List<String>> _listSegments(String dir) async {
    final List<AgentDirEntry> entries;
    try {
      entries = await _fs.listDir(dir);
    } on Object {
      return const [];
    }
    final paths = <String>[];
    for (final entry in entries) {
      final path = _fs.pathContext.join(dir, entry.name);
      if (entry.isDirectory) {
        try {
          for (final child in await _fs.listDir(path)) {
            if (!child.isDirectory && child.name.endsWith('.jsonl')) {
              paths.add(_fs.pathContext.join(path, child.name));
            }
          }
        } on Object {
          continue;
        }
      } else if (entry.name.endsWith('.jsonl')) {
        paths.add(path);
      }
    }
    paths.sort();
    return paths;
  }

  Future<bool> _isDirectory(String path) async {
    try {
      return (await _fs.stat(path)).isDirectory;
    } on Object {
      return false;
    }
  }

  void _consumeRecording(Map<String, dynamic> event) {
    final type = event['type'];
    final turnId =
        _string(event['turn_id']) ?? _map(event['ids'])?['turn_id'] as String?;
    final toolCallId =
        _string(event['tool_call_id']) ??
        _map(event['ids'])?['tool_call_id'] as String?;
    final loopId =
        _string(event['loop_id']) ?? _map(event['ids'])?['loop_id'] as String?;
    final data = _map(event['data']) ?? const {};
    switch (type) {
      case 'turn.started':
        if (turnId == null) return;
        _turns[turnId] = _RecordedTurn(
          id: turnId,
          isSubagent: data['is_subagent'] == true,
        );
      case 'loop.iteration.started':
        if (turnId != null && _turns[turnId]?.isSubagent == true) {
          final key = loopId ?? turnId;
          _subagentLoops[key] = (_subagentLoops[key] ?? 0) + 1;
        }
      case 'loop.iteration.finished':
        if (turnId != null && _turns[turnId]?.isSubagent == true) {
          final key = loopId ?? turnId;
          final count = (_subagentLoops[key] ?? 1) - 1;
          if (count <= 0) {
            _subagentLoops.remove(key);
          } else {
            _subagentLoops[key] = count;
          }
        }
      case 'tool.requested':
        if (toolCallId == null) return;
        final turn = turnId == null ? null : _turns[turnId];
        if (turn != null) _toolOwners[toolCallId] = turn;
        final args = _map(data['args']);
        if (_string(data['tool_name'])?.toLowerCase() == 'agent' &&
            args?['run_in_background'] == true) {
          _backgroundAgents.add(toolCallId);
        }
      case 'tool.read.diagnostic':
        if (toolCallId != null && _string(data['agent_id']) != null) {
          _childToolIds.add(toolCallId);
        }
    }
  }

  Future<void> _refreshMetadata() async {
    _lastMetadataRefresh = DateTime.now();
    final subagents = await _findSubagentsDir();
    if (subagents == null) return;
    final List<AgentDirEntry> entries;
    try {
      entries = await _fs.listDir(subagents);
    } on Object {
      return;
    }
    for (final entry in entries) {
      if (entry.isDirectory) continue;
      final path = _fs.pathContext.join(subagents, entry.name);
      if (entry.name.startsWith('agent-') &&
          entry.name.endsWith('.meta.json')) {
        final agentId = entry.name.substring(
          'agent-'.length,
          entry.name.length - '.meta.json'.length,
        );
        final json = await _readMap(path);
        final toolCallId = _string(json?['toolUseId']);
        if (toolCallId != null) {
          _bindAgent(agentId, toolCallId);
          _agentLabels[agentId] = _string(json?['agentType']) ?? agentId;
          _agentTasks[agentId] = _string(json?['description']) ?? '';
        }
      } else if (entry.name.startsWith('task-') &&
          entry.name.endsWith('.json')) {
        final json = await _readMap(path);
        final agentId = _string(json?['agentId']);
        final toolCallId = _string(json?['parentToolUseId']);
        if (agentId != null && toolCallId != null) {
          _bindAgent(agentId, toolCallId);
        }
        if (agentId != null) {
          final status = _string(json?['status'])?.toLowerCase();
          if (status != null) {
            _agentTerminal[agentId] = const {
              'completed',
              'failed',
              'cancelled',
              'canceled',
              'disconnected',
            }.contains(status);
          }
        }
      }
    }
  }

  void _bindAgent(String agentId, String toolCallId) {
    if (agentId.isEmpty || toolCallId.isEmpty) return;
    final previous = _toolCallByAgent[agentId];
    if (previous != null && previous != toolCallId) return;
    _agentByToolCall[toolCallId] = agentId;
    _toolCallByAgent[agentId] = toolCallId;
  }

  Future<String?> _findSubagentsDir() async {
    if (_subagentsDir != null && await _isDirectory(_subagentsDir!)) {
      return _subagentsDir;
    }
    final parent = await _locateParentTranscript();
    if (parent == null) return null;
    final path = _fs.pathContext.join(
      _fs.pathContext.dirname(parent),
      _fs.pathContext.basenameWithoutExtension(parent),
      'subagents',
    );
    if (!await _isDirectory(path)) return null;
    return _subagentsDir = path;
  }

  Future<String?> _locateParentTranscript() async {
    if (_parentPath != null && (await _fs.stat(_parentPath!)).isFile) {
      return _parentPath;
    }
    final projects = _fs.pathContext.join(_sessionToolDir, 'projects');
    final List<AgentDirEntry> entries;
    try {
      entries = await _fs.listDir(projects);
    } on Object {
      return null;
    }
    final fileName = '$_sessionId.jsonl';
    for (final entry in entries) {
      if (!entry.isDirectory) continue;
      final candidate = _fs.pathContext.join(projects, entry.name, fileName);
      if ((await _fs.stat(candidate)).isFile) return _parentPath = candidate;
    }
    return null;
  }

  Future<void> _refreshParentTranscript() async {
    final path = await _locateParentTranscript();
    if (path == null) return;
    final tail = _parentTail ??= _JsonlTail();
    await tail.refresh(_fs, path, _consumeParentTranscript);
  }

  void _consumeParentTranscript(Map<String, dynamic> event) {
    if (event['type'] != 'assistant' || event['isSidechain'] == true) return;
    final message = _map(event['message']);
    final id = _string(message?['id']) ?? _string(event['uuid']);
    final content = message?['content'];
    if (id == null || content is! List) return;
    for (var i = 0; i < content.length; i++) {
      final block = _map(content[i]);
      final type = _string(block?['type']);
      final text = type == 'text'
          ? _string(block?['text'])
          : type == 'thinking'
          ? _string(block?['thinking'])
          : null;
      if (text == null) continue;
      final key = '$id:$i:$type';
      final previous = _parentText[key];
      if (previous == null || text.length > previous.length) {
        _parentText[key] = text;
      }
    }
  }

  Future<Map<String, dynamic>?> _readMap(String path) async {
    try {
      final raw = await _fs.readString(path);
      if (raw == null) return null;
      final value = jsonDecode(raw);
      return value is Map ? Map<String, dynamic>.from(value) : null;
    } on Object {
      return null;
    }
  }

  Map<String, dynamic>? _decodeMap(String? raw) {
    if (raw == null) return null;
    try {
      final value = jsonDecode(raw);
      return value is Map ? Map<String, dynamic>.from(value) : null;
    } on FormatException {
      return null;
    }
  }

  Map<String, dynamic>? _map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : null;

  String? _string(Object? value) => value is String ? value : null;
}

enum _TextOwner { parent, child, ambiguous }

class _RecordedTurn {
  _RecordedTurn({required this.id, required this.isSubagent});

  final String id;
  final bool isSubagent;
}

class _PendingText {
  const _PendingText({required this.text, required this.thought});

  final String text;
  final bool thought;
}

class _JsonlTail {
  _JsonlTail();

  int _offset = 0;
  final List<int> _pending = [];

  Future<void> seekToEnd(AgentFileSystem fs, String path) async {
    try {
      final stat = await fs.stat(path);
      if (!stat.isFile) return;
      _offset = stat.size ?? 0;
      _pending.clear();
    } on Object {
      return;
    }
  }

  Future<void> refresh(
    AgentFileSystem fs,
    String path,
    void Function(Map<String, dynamic>) consume,
  ) async {
    final AgentFileStat stat;
    try {
      stat = await fs.stat(path);
    } on Object {
      return;
    }
    if (!stat.isFile) return;
    final size = stat.size ?? 0;
    if (size < _offset) {
      _offset = 0;
      _pending.clear();
    }
    if (size == _offset) return;
    final bytes = await fs.readBytesRange(path, _offset, size - _offset);
    if (bytes == null || bytes.isEmpty) return;
    _offset += bytes.length;
    _pending.addAll(bytes);
    var start = 0;
    for (var i = 0; i < _pending.length; i++) {
      if (_pending[i] != 10) continue;
      final line = utf8
          .decode(_pending.sublist(start, i), allowMalformed: true)
          .trim();
      start = i + 1;
      if (line.isEmpty) continue;
      try {
        final value = jsonDecode(line);
        if (value is Map) consume(Map<String, dynamic>.from(value));
      } on FormatException {
        continue;
      }
    }
    if (start > 0) _pending.removeRange(0, start);
  }
}
