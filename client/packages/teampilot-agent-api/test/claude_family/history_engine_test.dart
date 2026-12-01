import 'dart:convert';

import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('locateClaudeTranscript finds the pinned transcript under projects/',
      () async {
    final fs = _Fs()
      ..files['/root/projects/b/t1.jsonl'] = '{"type":"assistant",'
          '"message":{"id":"m1","content":[{"type":"text","text":"hi"}]}}';
    final located = await locateClaudeTranscript(_ctx(fs));
    expect(located, isNotNull);
    expect(located!.fragments.single.name, endsWith('t1.jsonl'));
  });

  test('locateClaudeTranscript returns null when nothing matches', () async {
    expect(await locateClaudeTranscript(_ctx(_Fs())), isNull);
  });

  test('compatible resolvers log through the injected AgentLogger', () async {
    final logger = _RecordingLogger();
    final resolver = ClaudeCompatibleSideResolver(logger: logger);
    final fs = _Fs()
      ..dirs.addAll(['/root/projects/b/t1/subagents'])
      ..files['/root/projects/b/t1/subagents/agent-bad.meta.json'] = '{not json';
    await resolver.resolve(
      part: _toolPart('agent'),
      ctx: _ctx(fs),
      parentHandle: null,
      rootTranscriptPath: '/root/projects/b/t1.jsonl',
    );
    expect(logger.warnings, isNotEmpty);
  });

  test('side resolver propagates transport failures only when asked', () async {
    final fs = _Fs()
      ..dirs.addAll(['/root/projects/b/t1/subagents'])
      ..throwingDirs.add('/root/projects/b/t1/subagents');
    final ctx = _ctx(fs);
    final part = _toolPart('agent');

    final propagating = ClaudeCompatibleSideResolver(
      isTransportFailure: (error) => true,
    );
    await expectLater(
      propagating.resolve(
        part: part,
        ctx: ctx,
        parentHandle: null,
        rootTranscriptPath: '/root/projects/b/t1.jsonl',
      ),
      throwsA(isA<StateError>()),
    );

    const swallowing = ClaudeCompatibleSideResolver();
    expect(
      await swallowing.resolve(
        part: part,
        ctx: ctx,
        parentHandle: null,
        rootTranscriptPath: '/root/projects/b/t1.jsonl',
      ),
      isNull,
    );
  });
}

AiToolCallPart _toolPart(String name) =>
    AiToolCallPart(toolCallId: 'c1', toolName: name);

SessionHistoryContext _ctx(_Fs fs) => SessionHistoryContext(
      fs: fs,
      taskId: 't1',
      env: const {},
      transcriptRoots: const ['/root'],
      bucket: 'b',
    );

final class _Fs implements AgentFileSystem {
  final Map<String, String> files = <String, String>{};
  final Set<String> dirs = <String>{};
  final Set<String> throwingDirs = <String>{};

  @override
  PathAddressing get addressing => PathAddressing.posix;

  Set<String> get _allDirs {
    final out = <String>{...dirs};
    for (final path in files.keys) {
      var current = p.posix.dirname(path);
      while (current != '/' && current.isNotEmpty) {
        out.add(current);
        final parent = p.posix.dirname(current);
        if (parent == current) break;
        current = parent;
      }
    }
    return out;
  }

  @override
  Future<AgentFileStat> stat(String path) async {
    final content = files[path];
    if (content != null) {
      return _Stat(
        exists: true,
        isFile: true,
        size: utf8.encode(content).length,
      );
    }
    return _Stat(exists: _allDirs.contains(path), isDirectory: true);
  }

  @override
  Future<String?> readString(String path) async => files[path];

  @override
  Future<List<int>?> readBytes(String path) async {
    final content = files[path];
    return content == null ? null : utf8.encode(content);
  }

  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length) async {
    final content = files[path];
    if (content == null) return null;
    final bytes = utf8.encode(content);
    if (offset >= bytes.length) return const [];
    final end = (offset + length).clamp(0, bytes.length);
    return bytes.sublist(offset, end);
  }

  @override
  Future<List<AgentDirEntry>> listDir(String path) async {
    if (throwingDirs.contains(path)) {
      throw StateError('transport closed: $path');
    }
    final entries = <AgentDirEntry>[];
    for (final file in files.keys) {
      if (p.posix.dirname(file) == path) {
        entries.add(_Entry(name: p.posix.basename(file), isDirectory: false));
      }
    }
    for (final dir in _allDirs) {
      if (p.posix.dirname(dir) == path) {
        entries.add(_Entry(name: p.posix.basename(dir), isDirectory: true));
      }
    }
    return entries;
  }

  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async =>
      const [];

  @override
  Future<void> ensureDir(String path) async {
    dirs.add(path);
  }

  @override
  Future<void> atomicWrite(String path, String content) async {
    files[path] = content;
  }

  @override
  Future<void> removeRecursive(String path) async {
    files.removeWhere((k, _) => k == path || k.startsWith('$path/'));
    dirs.removeWhere((d) => d == path || d.startsWith('$path/'));
  }
}

final class _RecordingLogger implements AgentLogger {
  @override
  void debug(String message, {Object? error, StackTrace? stackTrace}) {}

  final List<String> warnings = [];
  @override
  void info(String message, {Object? error, StackTrace? stackTrace}) {}
  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) =>
      warnings.add(message);
}

final class _Entry implements AgentDirEntry {
  const _Entry({required this.name, required this.isDirectory});

  @override
  final String name;
  @override
  final bool isDirectory;
}

final class _Stat implements AgentFileStat {
  const _Stat({
    this.exists = false,
    this.isFile = false,
    this.isDirectory = false,
    this.size,
  });

  @override
  final bool exists;
  @override
  final bool isFile;
  @override
  final bool isDirectory;
  @override
  final int? size;
  @override
  DateTime? get mtime => DateTime.utc(2026, 1, 1);
}
