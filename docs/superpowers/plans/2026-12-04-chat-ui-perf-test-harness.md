# Chat UI Performance Bench Harness Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a reusable, headless Flutter widget harness that measures chat transcript render cost under synthetic data and writes an AI-readable JSON report.

**Architecture:** A small library under `client/test/support/chat_ui_bench/` (transcript builder, harness shell, fluent `ChatBench` runner, result model, report writer) plus one entry test under `client/test/performance/`. The runner mounts the real `SessionHistoryThread` with `ExternalStoreAiThreadRuntime`, times `tester.pump()` with a `Stopwatch`, counts element rebuilds via `debugOnRebuildDirtyWidget`, and counts real markdown compiles via a new test-only counter in `tp_markdown`.

**Tech Stack:** Dart 3.8, Flutter 3.27, `flutter_test`, `ai_message_core`, `ai_message_ui`, `tp_markdown`.

## Global Constraints

- Never invoke `flutter test` directly. Always `cd client && dart run tool/run_tests.dart <path>`.
- Do not assert wall-clock time in any committed test. Only structural counts and schema shape.
- Default bench scale must stay tiny so a full suite run stays under a second; scale comes from environment variables.
- Framework code lives in `client/test/support/chat_ui_bench/`; the entry test lives in `client/test/performance/`.
- No production behavior changes beyond the test-only `messageContentCompiles` counter.
- Use `AppLogger`/`debugPrint` only in test code; no `print`.
- Keep each new file under the repo's normal size limits; do not add a README.

---

### Task 1: Markdown compile counter

**Files:**
- Modify: `client/packages/tp_markdown/lib/src/compile/content_compiler.dart`
- Test: `client/packages/tp_markdown/test/compile_count_test.dart`

**Interfaces:**
- Produces: `int messageContentCompiles` (test-visible global), incremented only on a cache miss; reset by `clearMessageContentCache()`.

- [ ] **Step 1: Write the failing test**

Create `client/packages/tp_markdown/test/compile_count_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:tp_markdown/tp_markdown.dart';

void main() {
  setUp(clearMessageContentCache);

  test('counts only real compiles', () {
    final before = messageContentCompiles;
    compileMarkdown('# a');
    expect(messageContentCompiles, before + 1);

    compileMarkdown('# a');
    expect(
      messageContentCompiles,
      before + 1,
      reason: 'a cache hit must not count as a compile',
    );
  });

  test('clearMessageContentCache resets the compile counter', () {
    compileMarkdown('# b');
    clearMessageContentCache();
    expect(messageContentCompiles, 0);
  });
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd client && dart run tool/run_tests.dart packages/tp_markdown/test/compile_count_test.dart`
Expected: FAIL — `messageContentCompiles` is not defined.

- [ ] **Step 3: Add the counter**

In `content_compiler.dart`, after the existing `messageContentCacheHits` declaration:

```dart
@visibleForTesting
int messageContentCompiles = 0;
```

In `clearMessageContentCache()` add:

```dart
messageContentCompiles = 0;
```

In `compileMarkdown`, in the cache-miss branch, immediately after `final compiled = MarkdownDocument(...)` closes:

```dart
messageContentCompiles++;
```

- [ ] **Step 4: Run it to verify it passes**

Run: `cd client && dart run tool/run_tests.dart packages/tp_markdown/test/compile_count_test.dart`
Expected: PASS (2 tests).

- [ ] **Step 5: Commit**

```bash
git add client/packages/tp_markdown/lib/src/compile/content_compiler.dart client/packages/tp_markdown/test/compile_count_test.dart
git commit -m "test(markdown): expose real compile count for benchmarks"
```

---

### Task 2: Transcript builder

**Files:**
- Create: `client/test/support/chat_ui_bench/transcript.dart`
- Test: `client/test/support/chat_ui_bench/transcript_test.dart`

**Interfaces:**
- Produces:
  - `ChatBenchTranscript({int seed = 7})`
  - `List<AiMessage> get messages`
  - `String get streamText`
  - `void userTurn(String text)`
  - `void assistantMarkdown({required int chars, String? initialText})`
  - `void toolChain({required int tools})`
  - `void compaction({int summaryChars = 400})`
  - `List<AiMessage> withStreamText(String text)`

- [ ] **Step 1: Write the failing test**

Create `client/test/support/chat_ui_bench/transcript_test.dart`:

```dart
import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'transcript.dart';

String _fingerprint(List<AiMessage> messages) => [
  for (final m in messages)
    '${m.id}|${m.role.name}|${[
      for (final p in m.parts)
        switch (p) {
          AiTextPart(:final text) => 'text:$text',
          AiReasoningPart(:final text) => 'reason:$text',
          AiToolCallPart(:final toolCallId, :final toolName) =>
            'tool:$toolCallId:$toolName',
          AiCompactionPart(:final compactionId) => 'compact:$compactionId',
          _ => 'other',
        },
    ].join(',')}',
].join('\n');

void main() {
  test('same parameters produce identical messages', () {
    final a = ChatBenchTranscript(seed: 7)
      ..userTurn('q')
      ..assistantMarkdown(chars: 300)
      ..toolChain(tools: 4);
    final b = ChatBenchTranscript(seed: 7)
      ..userTurn('q')
      ..assistantMarkdown(chars: 300)
      ..toolChain(tools: 4);

    expect(_fingerprint(a.messages), _fingerprint(b.messages));
  });

  test('assistantMarkdown hits the exact character target', () {
    final t = ChatBenchTranscript()..assistantMarkdown(chars: 1234);
    final part = t.messages.single.parts.single as AiTextPart;
    expect(part.text.length, 1234);
  });

  test('initialText starts the streaming tip empty', () {
    final t = ChatBenchTranscript()
      ..assistantMarkdown(chars: 500, initialText: '');
    final part = t.messages.single.parts.single as AiTextPart;
    expect(part.text, isEmpty);
    expect(t.streamText.length, 500);
  });

  test('withStreamText replaces only the stream target', () {
    final t = ChatBenchTranscript()
      ..userTurn('u')
      ..assistantMarkdown(chars: 100);

    final next = t.withStreamText('abc');

    expect((next.last.parts.single as AiTextPart).text, 'abc');
    expect(next.first, same(t.messages.first));
  });

  test('toolChain ends with a reasoning part', () {
    final t = ChatBenchTranscript()..toolChain(tools: 6);
    final parts = t.messages.single.parts;
    expect(parts.last, isA<AiReasoningPart>());
    expect(parts.whereType<AiToolCallPart>().length, 6);
  });

  test('withStreamText replaces the trailing reasoning part', () {
    final t = ChatBenchTranscript()..toolChain(tools: 3);
    final next = t.withStreamText('thinking more');
    expect((next.single.parts.last as AiReasoningPart).text, 'thinking more');
  });
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/support/chat_ui_bench/transcript_test.dart`
Expected: FAIL — `transcript.dart` does not exist.

- [ ] **Step 3: Write the implementation**

Create `client/test/support/chat_ui_bench/transcript.dart`:

````dart
import 'package:ai_message_core/ai_message_core.dart';

/// Deterministic synthetic transcript for the chat UI bench.
///
/// Same constructor arguments and the same call sequence always produce
/// byte-identical messages, so cost curves stay comparable between runs.
class ChatBenchTranscript {
  ChatBenchTranscript({int seed = 7}) : _seed = seed;

  final int _seed;
  final List<AiMessage> _messages = <AiMessage>[];
  int _messageSeq = 0;
  int _toolSeq = 0;

  String? _streamMessageId;
  String _streamText = '';
  int? _streamPartIndex;

  List<AiMessage> get messages => List<AiMessage>.unmodifiable(_messages);

  /// Full text of the part that [withStreamText] replaces.
  String get streamText => _streamText;

  void userTurn(String text) {
    _messages.add(
      AiMessage(
        id: _nextId(),
        role: AiRole.user,
        parts: <AiMessagePart>[AiTextPart(text: text)],
      ),
    );
  }

  void assistantMarkdown({required int chars, String? initialText}) {
    final text = _corpus(chars);
    final id = _nextId();
    _messages.add(
      AiMessage(
        id: id,
        role: AiRole.assistant,
        parts: <AiMessagePart>[AiTextPart(text: initialText ?? text)],
      ),
    );
    _streamMessageId = id;
    _streamText = text;
    _streamPartIndex = null;
  }

  void toolChain({required int tools}) {
    final id = _nextId();
    final parts = <AiMessagePart>[
      const AiReasoningPart(text: 'Planning the changes.'),
    ];
    for (var i = 0; i < tools; i++) {
      parts.add(_toolPart(i));
    }
    final tail = 'Still inspecting file $tools.';
    parts.add(AiReasoningPart(text: tail));
    _messages.add(AiMessage(id: id, role: AiRole.assistant, parts: parts));
    _streamMessageId = id;
    _streamText = tail;
    _streamPartIndex = parts.length - 1;
  }

  void compaction({int summaryChars = 400}) {
    _messages.add(
      AiMessage(
        id: _nextId(),
        role: AiRole.assistant,
        parts: <AiMessagePart>[
          AiCompactionPart(
            compactionId: 'c${_messages.length}',
            status: AiCompactionStatus.completed,
            summary: _corpus(summaryChars),
          ),
        ],
      ),
    );
  }

  /// Copy of [messages] with the stream target's text replaced by [text].
  List<AiMessage> withStreamText(String text) {
    final targetId = _streamMessageId;
    if (targetId == null) {
      throw StateError('ChatBenchTranscript has no stream target');
    }
    return <AiMessage>[
      for (final message in _messages)
        if (message.id == targetId) _replaceStreamPart(message, text) else message,
    ];
  }

  AiMessage _replaceStreamPart(AiMessage message, String text) {
    final index = _streamPartIndex ?? message.parts.length - 1;
    final parts = List<AiMessagePart>.of(message.parts);
    parts[index] = _streamPartIndex == null
        ? AiTextPart(text: text)
        : AiReasoningPart(text: text);
    return message.copyWith(parts: parts);
  }

  AiToolCallPart _toolPart(int i) {
    final id = 'tc${_toolSeq++}';
    return switch (i % 3) {
      0 => AiToolCallPart(
        toolCallId: id,
        toolName: 'Read',
        args: <String, Object?>{'file_path': '/repo/lib/src/file$i.dart'},
        status: AiToolCallStatus.complete,
        category: AiToolCallCategory.read,
        result: 'contents of file $i',
      ),
      1 => AiToolCallPart(
        toolCallId: id,
        toolName: 'Edit',
        args: <String, Object?>{
          'file_path': '/repo/lib/src/file$i.dart',
          'old_string': 'a',
          'new_string': 'b',
        },
        status: AiToolCallStatus.complete,
        category: AiToolCallCategory.edit,
        result: 'updated file $i',
      ),
      _ => AiToolCallPart(
        toolCallId: id,
        toolName: 'Bash',
        args: <String, Object?>{'command': 'ls -la /repo/src/$i'},
        status: AiToolCallStatus.complete,
        category: AiToolCallCategory.command,
        result: 'entry $i',
      ),
    };
  }

  String _nextId() => 'm${_seed}_${_messageSeq++}';

  String _corpus(int chars) {
    if (chars <= 0) return '';
    final buffer = StringBuffer();
    while (buffer.length < chars) {
      buffer.write(_block);
    }
    return buffer.toString().substring(0, chars);
  }
}

const String _block = '''
## Section

Some prose with **bold**, `inline code`, and a [link](https://example.com).

- item one
- item two
- item three

```dart
void main() {
  print('hello');
}
```

| key | value |
|-----|-------|
| a   | 1     |
| b   | 2     |

''';
````

- [ ] **Step 4: Run it to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/support/chat_ui_bench/transcript_test.dart`
Expected: PASS (6 tests).

- [ ] **Step 5: Commit**

```bash
git add client/test/support/chat_ui_bench/transcript.dart client/test/support/chat_ui_bench/transcript_test.dart
git commit -m "test(chat-bench): deterministic synthetic transcript builder"
```

---

### Task 3: Result model

**Files:**
- Create: `client/test/support/chat_ui_bench/result.dart`
- Test: `client/test/support/chat_ui_bench/result_test.dart`

**Interfaces:**
- Produces:
  - `BenchFrame({int index, int chars, int us, int builds, int compiles})` + `toJson()`
  - `BenchSample({int run, int us, int builds})` + `toJson()`
  - `BenchFrameSummary.of(List<BenchFrame>) → Map<String, Object?>`
  - `BenchSampleSummary.of(List<BenchSample>) → Map<String, Object?>`
  - `BenchScenarioResult` with `.frames(...)`, `.samples(...)`, `.toJson()`

- [ ] **Step 1: Write the failing test**

Create `client/test/support/chat_ui_bench/result_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';

import 'result.dart';

void main() {
  test('frame growth is last over first', () {
    final summary = BenchFrameSummary.of(const [
      BenchFrame(index: 0, chars: 10, us: 100, builds: 2, compiles: 1),
      BenchFrame(index: 1, chars: 20, us: 400, builds: 2, compiles: 1),
    ]);
    expect(summary['growth'], 4.0);
    expect(summary['firstUs'], 100);
    expect(summary['lastUs'], 400);
    expect(summary['compileFrames'], 2);
  });

  test('growth is null when the first frame took zero microseconds', () {
    final summary = BenchFrameSummary.of(const [
      BenchFrame(index: 0, chars: 0, us: 0, builds: 1, compiles: 0),
      BenchFrame(index: 1, chars: 10, us: 50, builds: 1, compiles: 1),
    ]);
    expect(summary['growth'], isNull);
  });

  test('sample summary reports median and range', () {
    final summary = BenchSampleSummary.of(const [
      BenchSample(run: 0, us: 300, builds: 10),
      BenchSample(run: 1, us: 100, builds: 10),
      BenchSample(run: 2, us: 200, builds: 10),
    ]);
    expect(summary['medianUs'], 200);
    expect(summary['minUs'], 100);
    expect(summary['maxUs'], 300);
  });

  test('scenario JSON carries id, params, payload and summary', () {
    final result = BenchScenarioResult.samples(
      id: 'cold_render',
      params: const {'turns': 2},
      samples: const [BenchSample(run: 0, us: 100, builds: 5)],
    );
    final json = result.toJson();
    expect(json['id'], 'cold_render');
    expect(json['params'], {'turns': 2});
    expect(json['samples'], hasLength(1));
    expect((json['summary'] as Map)['medianUs'], 100);
    expect(json.containsKey('frames'), isFalse);
  });
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/support/chat_ui_bench/result_test.dart`
Expected: FAIL — `result.dart` does not exist.

- [ ] **Step 3: Write the implementation**

Create `client/test/support/chat_ui_bench/result.dart`:

```dart
/// One timed frame of a streaming or chain scenario.
class BenchFrame {
  const BenchFrame({
    required this.index,
    required this.chars,
    required this.us,
    required this.builds,
    required this.compiles,
  });

  final int index;
  final int chars;
  final int us;
  final int builds;
  final int compiles;

  Map<String, Object?> toJson() => <String, Object?>{
    'i': index,
    'chars': chars,
    'us': us,
    'builds': builds,
    'compiles': compiles,
  };
}

/// One timed run of a cold-render scenario.
class BenchSample {
  const BenchSample({required this.run, required this.us, required this.builds});

  final int run;
  final int us;
  final int builds;

  Map<String, Object?> toJson() => <String, Object?>{
    'run': run,
    'us': us,
    'builds': builds,
  };
}

class BenchFrameSummary {
  static Map<String, Object?> of(List<BenchFrame> frames) {
    if (frames.isEmpty) {
      return const <String, Object?>{
        'firstUs': 0,
        'lastUs': 0,
        'medianUs': 0,
        'p95Us': 0,
        'growth': null,
        'compileFrames': 0,
      };
    }
    final sorted = frames.map((f) => f.us).toList()..sort();
    final first = frames.first.us;
    final last = frames.last.us;
    return <String, Object?>{
      'firstUs': first,
      'lastUs': last,
      'medianUs': _median(sorted),
      'p95Us': sorted[((sorted.length - 1) * 0.95).round()],
      'growth': first == 0 ? null : last / first,
      'compileFrames': frames.where((f) => f.compiles > 0).length,
    };
  }
}

class BenchSampleSummary {
  static Map<String, Object?> of(List<BenchSample> samples) {
    if (samples.isEmpty) {
      return const <String, Object?>{'medianUs': 0, 'minUs': 0, 'maxUs': 0};
    }
    final sorted = samples.map((s) => s.us).toList()..sort();
    return <String, Object?>{
      'medianUs': _median(sorted),
      'minUs': sorted.first,
      'maxUs': sorted.last,
    };
  }
}

/// One scenario's payload plus its derived summary.
class BenchScenarioResult {
  const BenchScenarioResult._({
    required this.id,
    required this.params,
    required this.frames,
    required this.samples,
    required this.error,
  });

  factory BenchScenarioResult.frames({
    required String id,
    required Map<String, Object?> params,
    required List<BenchFrame> frames,
    String? error,
  }) => BenchScenarioResult._(
    id: id,
    params: params,
    frames: frames,
    samples: null,
    error: error,
  );

  factory BenchScenarioResult.samples({
    required String id,
    required Map<String, Object?> params,
    required List<BenchSample> samples,
    String? error,
  }) => BenchScenarioResult._(
    id: id,
    params: params,
    frames: null,
    samples: samples,
    error: error,
  );

  final String id;
  final Map<String, Object?> params;
  final List<BenchFrame>? frames;
  final List<BenchSample>? samples;
  final String? error;

  Map<String, Object?> toJson() {
    final payload = frames != null
        ? <String, Object?>{
            'frames': <Object?>[for (final f in frames!) f.toJson()],
            'summary': BenchFrameSummary.of(frames!),
          }
        : <String, Object?>{
            'samples': <Object?>[for (final s in samples!) s.toJson()],
            'summary': BenchSampleSummary.of(samples!),
          };
    return <String, Object?>{
      'id': id,
      'params': params,
      ...payload,
      if (error != null) 'error': error,
    };
  }
}

int _median(List<int> sorted) {
  if (sorted.isEmpty) return 0;
  final middle = sorted.length ~/ 2;
  if (sorted.length.isOdd) return sorted[middle];
  return ((sorted[middle - 1] + sorted[middle]) / 2).round();
}
```

- [ ] **Step 4: Run it to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/support/chat_ui_bench/result_test.dart`
Expected: PASS (4 tests).

- [ ] **Step 5: Commit**

```bash
git add client/test/support/chat_ui_bench/result.dart client/test/support/chat_ui_bench/result_test.dart
git commit -m "test(chat-bench): result model with AI-readable summaries"
```

---

### Task 4: Report writer

**Files:**
- Create: `client/test/support/chat_ui_bench/report.dart`
- Test: `client/test/support/chat_ui_bench/report_test.dart`

**Interfaces:**
- Consumes: `BenchScenarioResult` from Task 3.
- Produces:
  - `BenchReport({required List<BenchScenarioResult> scenarios})`
  - `Map<String, Object?> toJson()`
  - `Future<File> write({String path = 'build/chat_ui_bench.json'})`
  - `void printSummary()`

- [ ] **Step 1: Write the failing test**

Create `client/test/support/chat_ui_bench/report_test.dart`:

```dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'report.dart';
import 'result.dart';

void main() {
  test('write creates parent directories and emits the schema', () async {
    final dir = await Directory.systemTemp.createTemp('chat_bench_report_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final report = BenchReport(
      scenarios: [
        BenchScenarioResult.samples(
          id: 'cold_render',
          params: const {'turns': 2},
          samples: const [BenchSample(run: 0, us: 100, builds: 5)],
        ),
      ],
    );

    final file = await report.write(path: '${dir.path}/nested/out.json');
    final json = jsonDecode(await file.readAsString()) as Map<String, Object?>;

    expect(json['schema'], 'chat_ui_bench/1');
    expect(json['notes'], isA<List<Object?>>());
    final scenarios = json['scenarios'] as List<Object?>;
    expect((scenarios.single as Map<String, Object?>)['id'], 'cold_render');
  });

  test('toJson carries environment metadata', () {
    final json = BenchReport(scenarios: const []).toJson();
    final env = json['env'] as Map<String, Object?>;
    expect(env['gitSha'], isA<String>());
    expect(env['viewSize'], [600, 400]);
    expect(env['dpr'], 1.0);
    expect(env['locale'], 'en');
  });
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/support/chat_ui_bench/report_test.dart`
Expected: FAIL — `report.dart` does not exist.

- [ ] **Step 3: Write the implementation**

Create `client/test/support/chat_ui_bench/report.dart`:

```dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'result.dart';

/// The JSON artifact is the primary output; console lines are a courtesy.
class BenchReport {
  BenchReport({
    required this.scenarios,
    List<String> extraNotes = const <String>[],
  }) : _extraNotes = extraNotes;

  final List<BenchScenarioResult> scenarios;
  final List<String> _extraNotes;

  Map<String, Object?> toJson() => <String, Object?>{
    'schema': 'chat_ui_bench/1',
    'generatedAt': DateTime.now().toUtc().toIso8601String(),
    'env': _environment(),
    'scenarios': <Object?>[for (final scenario in scenarios) scenario.toJson()],
    'notes': <String>[
      'raster not measured',
      'Ahem font',
      'fake clock',
      ..._extraNotes,
    ],
  };

  Future<File> write({String path = 'build/chat_ui_bench.json'}) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(toJson()),
    );
    return file;
  }

  void printSummary() {
    for (final scenario in scenarios) {
      final json = scenario.toJson();
      final summary = json['summary'] as Map<String, Object?>;
      debugPrint(
        '${scenario.id} '
        'frames=${scenario.frames?.length ?? 0} '
        'samples=${scenario.samples?.length ?? 0} '
        'medianUs=${summary['medianUs']} '
        'growth=${summary['growth']} '
        'compileFrames=${summary['compileFrames'] ?? 0}',
      );
    }
  }
}

Map<String, Object?> _environment() => <String, Object?>{
  'gitSha': _gitSha(),
  'dart': Platform.version.split(' ').first,
  'flutter': Platform.environment['FLUTTER_VERSION'] ?? 'unknown',
  'viewSize': const <int>[600, 400],
  'dpr': 1.0,
  'locale': 'en',
  'font': 'Ahem (flutter_test default)',
};

String _gitSha() {
  try {
    final result = Process.runSync('git', <String>[
      'rev-parse',
      '--short',
      'HEAD',
    ]);
    final sha = result.stdout.toString().trim();
    return sha.isEmpty ? 'unknown' : sha;
  } on Object {
    return 'unknown';
  }
}
```

- [ ] **Step 4: Run it to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/support/chat_ui_bench/report_test.dart`
Expected: PASS (2 tests).

- [ ] **Step 5: Commit**

```bash
git add client/test/support/chat_ui_bench/report.dart client/test/support/chat_ui_bench/report_test.dart
git commit -m "test(chat-bench): JSON report writer"
```

---

### Task 5: Harness shell

**Files:**
- Create: `client/test/support/chat_ui_bench/harness.dart`
- Test: `client/test/support/chat_ui_bench/harness_test.dart`

**Interfaces:**
- Consumes: `AiThreadRuntime`, `SessionHistoryThread`, `AiMessageTheme`.
- Produces:
  - `ChatBenchHarness({required AiThreadRuntime runtime, SessionHistoryLiveChrome liveChrome = none, double width = 600, double height = 400, Key? key})`

- [ ] **Step 1: Write the failing test**

Create `client/test/support/chat_ui_bench/harness_test.dart`:

```dart
import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  testWidgets('mounts the real thread and renders a user message', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final runtime = ExternalStoreAiThreadRuntime()
      ..setMessages(const [
        AiMessage(
          id: 'm0',
          role: AiRole.user,
          parts: [AiTextPart(text: 'hello harness')],
        ),
      ]);

    await tester.pumpWidget(ChatBenchHarness(runtime: runtime));
    await tester.pump();

    expect(find.textContaining('hello harness'), findsWidgets);
  });
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/support/chat_ui_bench/harness_test.dart`
Expected: FAIL — `harness.dart` does not exist.

- [ ] **Step 3: Write the implementation**

Create `client/test/support/chat_ui_bench/harness.dart`:

```dart
import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:flutter/material.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/pages/chat/session_history_live_chrome.dart';
import 'package:teampilot/pages/chat/session_history_thread.dart';
import 'package:teampilot/services/chat/rewind/seat_branches.dart';
import 'package:teampilot/services/chat/send/send_state.dart';

/// Mounts the real transcript with production widgets and fake data.
///
/// Tickers are disabled so the running footer spinner does not add per-frame
/// work. `liveChrome` still drives `liveTurn`, so streaming throttling and
/// chain auto-expand behave as they do in production.
class ChatBenchHarness extends StatelessWidget {
  const ChatBenchHarness({
    required this.runtime,
    this.liveChrome = SessionHistoryLiveChrome.none,
    this.width = 600,
    this.height = 400,
    super.key,
  });

  final AiThreadRuntime runtime;
  final SessionHistoryLiveChrome liveChrome;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: appLocalizationsSupportedLocales,
      locale: const Locale('en'),
      theme: ThemeData(
        extensions: [AiMessageTheme.test(cotExpandLatestOnOpen: true)],
      ),
      home: Scaffold(
        body: TickerMode(
          enabled: false,
          child: SizedBox(
            width: width,
            height: height,
            child: SessionHistoryThread(
              runtime: runtime,
              hasOlder: false,
              isLoadingOlder: false,
              liveChrome: liveChrome,
              branches: const SeatBranches.empty(),
              sends: const SendState(),
            ),
          ),
        ),
      ),
    );
  }
}
```

- [ ] **Step 4: Run it to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/support/chat_ui_bench/harness_test.dart`
Expected: PASS (1 test).

- [ ] **Step 5: Commit**

```bash
git add client/test/support/chat_ui_bench/harness.dart client/test/support/chat_ui_bench/harness_test.dart
git commit -m "test(chat-bench): harness mounting the real transcript"
```

---

### Task 6: Runner — cold render

**Files:**
- Create: `client/test/support/chat_ui_bench/bench.dart`
- Test: `client/test/support/chat_ui_bench/bench_cold_test.dart`

**Interfaces:**
- Consumes: `ChatBenchTranscript`, `ChatBenchHarness`, `BenchScenarioResult`, `BenchSample`.
- Produces:
  - `ChatBench(WidgetTester tester)`
  - `void prepareView({double width = 600, double height = 400})`
  - `Future<void> measureCold(ChatBenchTranscript transcript, {int repeats = 3})`
  - `BenchReport finish()`
  - `void dispose()`

- [ ] **Step 1: Write the failing test**

Create `client/test/support/chat_ui_bench/bench_cold_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';

import 'bench.dart';
import 'transcript.dart';

void main() {
  testWidgets('cold render records one sample per repeat', (tester) async {
    final bench = ChatBench(tester)..prepareView();
    final transcript = ChatBenchTranscript()
      ..userTurn('hi')
      ..assistantMarkdown(chars: 200);

    await bench.measureCold(transcript, repeats: 2);
    final report = bench.finish();
    final scenarios = report.toJson()['scenarios'] as List<Object?>;
    final scenario = scenarios.single as Map<String, Object?>;

    expect(scenario['id'], 'cold_render');
    expect(scenario['samples'], hasLength(2));
    for (final sample in scenario['samples'] as List<Object?>) {
      expect((sample as Map<String, Object?>)['builds'], greaterThan(0));
    }
  });
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/support/chat_ui_bench/bench_cold_test.dart`
Expected: FAIL — `bench.dart` does not exist.

- [ ] **Step 3: Write the implementation**

Create `client/test/support/chat_ui_bench/bench.dart`:

```dart
import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/pages/chat/session_history_live_chrome.dart';

import 'harness.dart';
import 'report.dart';
import 'result.dart';
import 'transcript.dart';

/// Fluent runner: prepare the view, run scenarios, then [finish] for a report.
class ChatBench {
  ChatBench(this.tester);

  final WidgetTester tester;

  final List<BenchScenarioResult> _results = <BenchScenarioResult>[];
  RebuildDirtyWidgetCallback? _previousHook;
  int _builds = 0;
  bool _hooked = false;
  ExternalStoreAiThreadRuntime? _runtime;
  BenchReport? _finished;

  void prepareView({double width = 600, double height = 400}) {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> measureCold(
    ChatBenchTranscript transcript, {
    int repeats = 3,
  }) async {
    _hookBuilds();
    final params = <String, Object?>{
      'turns': transcript.messages.length,
      'repeats': repeats,
    };
    final samples = <BenchSample>[];
    try {
      for (var run = 0; run < repeats; run++) {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        final runtime = ExternalStoreAiThreadRuntime()
          ..setMessages(transcript.messages);
        final before = _builds;
        final stopwatch = Stopwatch()..start();
        await tester.pumpWidget(ChatBenchHarness(runtime: runtime));
        stopwatch.stop();

        samples.add(
          BenchSample(
            run: run,
            us: stopwatch.elapsedMicroseconds,
            builds: _builds - before,
          ),
        );
        await tester.pump();
      }
    } on Object catch (error) {
      _results.add(
        BenchScenarioResult.samples(
          id: 'cold_render',
          params: params,
          samples: samples,
          error: '$error',
        ),
      );
      rethrow;
    }

    _results.add(
      BenchScenarioResult.samples(
        id: 'cold_render',
        params: params,
        samples: samples,
      ),
    );
  }

  BenchReport finish({List<String> extraNotes = const <String>[]}) {
    final finished = _finished;
    if (finished != null) return finished;
    _unhookBuilds();
    final report = BenchReport(
      scenarios: List.unmodifiable(_results),
      extraNotes: extraNotes,
    );
    _finished = report;
    return report;
  }

  void dispose() => _unhookBuilds();

  void _hookBuilds() {
    if (_hooked) return;
    _previousHook = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
      _previousHook?.call(element, builtOnce);
      _builds++;
    };
    _hooked = true;
    addTearDown(_unhookBuilds);
  }

  void _unhookBuilds() {
    if (!_hooked) return;
    debugOnRebuildDirtyWidget = _previousHook;
    _hooked = false;
  }
}
```

- [ ] **Step 4: Run it to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/support/chat_ui_bench/bench_cold_test.dart`
Expected: PASS (1 test).

- [ ] **Step 5: Commit**

```bash
git add client/test/support/chat_ui_bench/bench.dart client/test/support/chat_ui_bench/bench_cold_test.dart
git commit -m "test(chat-bench): cold render measurement"
```

---

### Task 7: Runner — streaming append

**Files:**
- Modify: `client/test/support/chat_ui_bench/bench.dart`
- Test: `client/test/support/chat_ui_bench/bench_stream_test.dart`

**Interfaces:**
- Produces: `Future<void> measureStream(ChatBenchTranscript transcript, {int prefixes = 5, int stepMs = 16, int warmupSteps = 5})`
- Consumes: `messageContentCompiles`, `clearMessageContentCache` from `package:tp_markdown/tp_markdown.dart`.

- [ ] **Step 1: Write the failing test**

Create `client/test/support/chat_ui_bench/bench_stream_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';

import 'bench.dart';
import 'transcript.dart';

void main() {
  testWidgets('stream records one frame per prefix and ends at full length', (
    tester,
  ) async {
    final bench = ChatBench(tester)..prepareView();
    final transcript = ChatBenchTranscript()
      ..userTurn('hi')
      ..assistantMarkdown(chars: 400, initialText: '');

    await bench.measureStream(transcript, prefixes: 4, stepMs: 80);
    final report = bench.finish();
    final scenarios = report.toJson()['scenarios'] as List<Object?>;
    final scenario = scenarios.single as Map<String, Object?>;
    final frames = scenario['frames'] as List<Object?>;

    expect(scenario['id'], 'stream_append');
    expect(frames, hasLength(4));
    expect((frames.last as Map<String, Object?>)['chars'], 400);
    expect(
      (scenario['summary'] as Map<String, Object?>)['compileFrames'],
      greaterThan(0),
    );
  });
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/support/chat_ui_bench/bench_stream_test.dart`
Expected: FAIL — `measureStream` is not defined.

- [ ] **Step 3: Add the implementation**

In `bench.dart`, add the import:

```dart
import 'package:tp_markdown/tp_markdown.dart';
```

Add the method after `measureCold`:

```dart
Future<void> measureStream(
  ChatBenchTranscript transcript, {
  int prefixes = 5,
  int stepMs = 16,
  int warmupSteps = 5,
}) async {
  _hookBuilds();
  final full = transcript.streamText;
  if (full.isEmpty) {
    throw StateError('ChatBenchTranscript has no non-empty stream text');
  }

  await _mount(transcript, SessionHistoryLiveChrome.running, '');
  for (var i = 1; i <= warmupSteps; i++) {
    final chars = (full.length * i / (warmupSteps + 1)).floor();
    await _setTipAndPump(transcript, full.substring(0, chars), stepMs);
  }

  clearMessageContentCache();
  await _setTipAndPump(transcript, '', stepMs);

  final params = <String, Object?>{
    'baseTurns': transcript.messages.length - 1,
    'prefixes': prefixes,
    'totalChars': full.length,
    'stepMs': stepMs,
  };
  final frames = <BenchFrame>[];
  try {
    for (var i = 0; i < prefixes; i++) {
      final chars = ((i + 1) * full.length / prefixes).floor();
      final beforeBuilds = _builds;
      final beforeCompiles = messageContentCompiles;
      final stopwatch = Stopwatch()..start();
      await _setTipAndPump(transcript, full.substring(0, chars), stepMs);
      stopwatch.stop();
      frames.add(
        BenchFrame(
          index: i,
          chars: chars,
          us: stopwatch.elapsedMicroseconds,
          builds: _builds - beforeBuilds,
          compiles: messageContentCompiles - beforeCompiles,
        ),
      );
    }
  } on Object catch (error) {
    _results.add(
      BenchScenarioResult.frames(
        id: 'stream_append',
        params: params,
        frames: frames,
        error: '$error',
      ),
    );
    rethrow;
  }

  _results.add(
    BenchScenarioResult.frames(
      id: 'stream_append',
      params: params,
      frames: frames,
    ),
  );
}

Future<void> _mount(
  ChatBenchTranscript transcript,
  SessionHistoryLiveChrome liveChrome,
  String tipText,
) async {
  _runtime = ExternalStoreAiThreadRuntime()
    ..setMessages(transcript.withStreamText(tipText));
  await tester.pumpWidget(
    ChatBenchHarness(runtime: _runtime!, liveChrome: liveChrome),
  );
  await tester.pump();
}

Future<void> _setTipAndPump(
  ChatBenchTranscript transcript,
  String text,
  int stepMs,
) async {
  _runtime!.setMessages(transcript.withStreamText(text));
  await tester.pump(Duration(milliseconds: stepMs));
}
```

- [ ] **Step 4: Run it to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/support/chat_ui_bench/bench_stream_test.dart`
Expected: PASS (1 test).

- [ ] **Step 5: Commit**

```bash
git add client/test/support/chat_ui_bench/bench.dart client/test/support/chat_ui_bench/bench_stream_test.dart
git commit -m "test(chat-bench): streaming append measurement"
```

---

### Task 8: Runner — tool chain

**Files:**
- Modify: `client/test/support/chat_ui_bench/bench.dart`
- Test: `client/test/support/chat_ui_bench/bench_chain_test.dart`

**Interfaces:**
- Produces: `Future<void> measureChain(ChatBenchTranscript transcript, {required bool expanded, int prefixes = 5, int stepMs = 16, int warmupSteps = 3})`

- [ ] **Step 1: Write the failing test**

Create `client/test/support/chat_ui_bench/bench_chain_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';

import 'bench.dart';
import 'transcript.dart';

void main() {
  testWidgets('chain records collapsed and expanded scenarios', (tester) async {
    final bench = ChatBench(tester)..prepareView();
    final transcript = ChatBenchTranscript()
      ..userTurn('go')
      ..toolChain(tools: 6);

    await bench.measureChain(transcript, expanded: false, prefixes: 3, stepMs: 80);
    await bench.measureChain(transcript, expanded: true, prefixes: 3, stepMs: 80);

    final scenarios =
        bench.finish().toJson()['scenarios'] as List<Object?>;
    final ids = [
      for (final scenario in scenarios)
        (scenario as Map<String, Object?>)['id'],
    ];

    expect(ids, ['tool_chain_collapsed', 'tool_chain_expanded']);
    for (final scenario in scenarios) {
      final map = scenario as Map<String, Object?>;
      expect(map['frames'], hasLength(3));
    }
  });
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/support/chat_ui_bench/bench_chain_test.dart`
Expected: FAIL — `measureChain` is not defined.

- [ ] **Step 3: Add the implementation**

In `bench.dart`, add after `measureStream`:

```dart
Future<void> measureChain(
  ChatBenchTranscript transcript, {
  required bool expanded,
  int prefixes = 5,
  int stepMs = 16,
  int warmupSteps = 3,
}) async {
  _hookBuilds();
  final full = transcript.streamText;
  if (full.isEmpty) {
    throw StateError('ChatBenchTranscript has no non-empty stream text');
  }
  final liveChrome = expanded
      ? SessionHistoryLiveChrome.running
      : SessionHistoryLiveChrome.none;

  await _mount(transcript, liveChrome, full);
  for (var i = 1; i <= warmupSteps; i++) {
    final chars = (full.length * i / (warmupSteps + 1)).floor();
    await _setTipAndPump(transcript, full.substring(0, chars), stepMs);
  }

  clearMessageContentCache();
  final id = expanded ? 'tool_chain_expanded' : 'tool_chain_collapsed';
  final params = <String, Object?>{
    'tools': transcript.messages.last.parts.whereType<AiToolCallPart>().length,
    'prefixes': prefixes,
    'stepMs': stepMs,
  };
  final frames = <BenchFrame>[];
  try {
    for (var i = 0; i < prefixes; i++) {
      final chars = ((i + 1) * full.length / prefixes).floor();
      final beforeBuilds = _builds;
      final beforeCompiles = messageContentCompiles;
      final stopwatch = Stopwatch()..start();
      await _setTipAndPump(transcript, full.substring(0, chars), stepMs);
      stopwatch.stop();
      frames.add(
        BenchFrame(
          index: i,
          chars: chars,
          us: stopwatch.elapsedMicroseconds,
          builds: _builds - beforeBuilds,
          compiles: messageContentCompiles - beforeCompiles,
        ),
      );
    }
  } on Object catch (error) {
    _results.add(
      BenchScenarioResult.frames(
        id: id,
        params: params,
        frames: frames,
        error: '$error',
      ),
    );
    rethrow;
  }

  _results.add(
    BenchScenarioResult.frames(id: id, params: params, frames: frames),
  );
}
```

Note: `warmupSteps` here reuses the *same* text values as the first timed frames when `prefixes == warmupSteps + 1`; the `clearMessageContentCache()` call before timing keeps compile counts honest.

- [ ] **Step 4: Run it to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/support/chat_ui_bench/bench_chain_test.dart`
Expected: PASS (1 test).

- [ ] **Step 5: Commit**

```bash
git add client/test/support/chat_ui_bench/bench.dart client/test/support/chat_ui_bench/bench_chain_test.dart
git commit -m "test(chat-bench): tool chain collapsed and expanded measurement"
```

---

### Task 9: Entry test and scale knobs

**Files:**
- Create: `client/test/performance/chat_ui_bench_test.dart`
- Create: `client/test/support/chat_ui_bench/bench_smoke_test.dart`

**Interfaces:**
- Consumes everything above.
- Produces: a runnable diagnostic entry that writes `build/chat_ui_bench.json`.

- [ ] **Step 1: Write the failing test**

Create `client/test/support/chat_ui_bench/bench_smoke_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';

import 'bench.dart';
import 'transcript.dart';

void main() {
  testWidgets('smoke: all scenarios emit the required schema keys', (
    tester,
  ) async {
    final bench = ChatBench(tester)..prepareView();
    final transcript = ChatBenchTranscript()
      ..userTurn('hello')
      ..assistantMarkdown(chars: 120);

    await bench.measureCold(transcript, repeats: 1);
    await bench.measureStream(transcript, prefixes: 2, stepMs: 80, warmupSteps: 1);
    await bench.measureChain(
      transcript..toolChain(tools: 2),
      expanded: false,
      prefixes: 2,
      stepMs: 80,
      warmupSteps: 1,
    );

    final json = bench.finish().toJson();
    expect(json['schema'], 'chat_ui_bench/1');
    final scenarios = json['scenarios'] as List<Object?>;
    expect(scenarios, hasLength(3));
    for (final scenario in scenarios) {
      final map = scenario as Map<String, Object?>;
      expect(map['id'], isA<String>());
      expect(map['params'], isA<Map<String, Object?>>());
      expect(map['summary'], isA<Map<String, Object?>>());
      final frames = map['frames'] as List<Object?>?;
      final samples = map['samples'] as List<Object?>?;
      expect(frames != null || samples != null, isTrue);
    }
  });
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/support/chat_ui_bench/bench_smoke_test.dart`
Expected: FAIL — the smoke test file does not exist yet.

- [ ] **Step 3: Write the entry test**

Create `client/test/performance/chat_ui_bench_test.dart`:

```dart
@Tags(['performance'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/chat_ui_bench/bench.dart';
import '../support/chat_ui_bench/transcript.dart';

class _Env {
  final List<String> notes = <String>[];

  int intValue(String name, int fallback) {
    final raw = Platform.environment[name];
    if (raw == null) return fallback;
    final value = int.tryParse(raw);
    if (value == null) {
      notes.add('invalid $name="$raw"; used $fallback');
      return fallback;
    }
    return value;
  }
}

void main() {
  testWidgets('chat ui bench', (tester) async {
    final env = _Env();
    final turns = env.intValue('BENCH_TURNS', 2);
    final chars = env.intValue('BENCH_CHARS', 200);
    final tools = env.intValue('BENCH_TOOLS', 3);
    final prefixes = env.intValue('BENCH_PREFIXES', 5);
    final repeats = env.intValue('BENCH_REPEATS', 3);
    final stepMs = env.intValue('BENCH_STEP_MS', 16);
    final out = Platform.environment['BENCH_OUT'] ?? 'build/chat_ui_bench.json';

    final transcript = ChatBenchTranscript();
    for (var i = 0; i < turns; i++) {
      transcript
        ..userTurn('question $i')
        ..assistantMarkdown(chars: chars);
    }

    // The chain scenario needs its own tip that ends in reasoning, otherwise
    // measureStream would stream the chain tail instead of markdown.
    final chainTranscript = ChatBenchTranscript()
      ..userTurn('refactor the parser')
      ..toolChain(tools: tools);

    final bench = ChatBench(tester)..prepareView();
    await bench.measureCold(transcript, repeats: repeats);
    await bench.measureStream(transcript, prefixes: prefixes, stepMs: stepMs);
    await bench.measureChain(
      chainTranscript,
      expanded: false,
      prefixes: prefixes,
      stepMs: stepMs,
    );
    await bench.measureChain(
      chainTranscript,
      expanded: true,
      prefixes: prefixes,
      stepMs: stepMs,
    );

    final report = bench.finish(extraNotes: env.notes);
    final file = await report.write(path: out);
    report.printSummary();
    debugPrint('wrote ${file.path}');
  });
}
```

- [ ] **Step 4: Run the smoke test**

Run: `cd client && dart run tool/run_tests.dart test/support/chat_ui_bench/bench_smoke_test.dart`
Expected: PASS (1 test).

- [ ] **Step 5: Run the entry test at default scale**

Run: `cd client && dart run tool/run_tests.dart test/performance/chat_ui_bench_test.dart`
Expected: PASS; prints four scenario lines and `wrote build/chat_ui_bench.json`.

- [ ] **Step 6: Run the entry test at diagnostic scale**

Run:

```bash
cd client && BENCH_TURNS=50 BENCH_CHARS=5000 BENCH_TOOLS=30 \
  BENCH_PREFIXES=40 BENCH_REPEATS=3 \
  dart run tool/run_tests.dart test/performance/chat_ui_bench_test.dart
```

Expected: PASS; `build/chat_ui_bench.json` contains non-zero `growth` for `stream_append` and per-frame `compiles`.

- [ ] **Step 7: Analyze and commit**

Run `cd client && dart analyze test/support/chat_ui_bench test/performance/chat_ui_bench_test.dart` and expect no issues.

```bash
git add client/test/performance/chat_ui_bench_test.dart client/test/support/chat_ui_bench/bench_smoke_test.dart
git commit -m "test(chat-bench): diagnostic entry with env-driven scale"
```

---

## Self-Review

**Spec coverage**

| Spec section | Task |
|---|---|
| Deterministic transcript builder | 2 |
| Harness mounting real thread, liveChrome, TickerMode | 5 |
| Stopwatch measurement + 3 repeats + median | 3, 6 |
| Per-frame `builds` via `debugOnRebuildDirtyWidget` | 6 |
| Per-frame `compiles` via new counter | 1, 7 |
| Streaming sawtooth (16 ms / 80 ms) | 7 |
| Chain collapsed and expanded | 8 |
| JSON schema, env metadata, notes | 3, 4 |
| Console summary | 4 |
| Scale env vars, tiny defaults | 9 |
| Error handling (idempotent finish, missing stream target, bad env note, partial result + rethrow) | 6, 7, 8, 9 |
| Framework self-test | 9 |
| Run command via `run_tests.dart` | 9 |

**Placeholder scan:** No TBD/TODO; every step has code or an exact command.

**Type consistency:** `BenchFrame.index/chars/us/builds/compiles`, `BenchSample.run/us/builds`, `BenchScenarioResult.frames/samples`, `ChatBench.measureCold/measureStream/measureChain/finish` are used with the same names in every task. `messageContentCompiles` is defined in Task 1 and consumed in Tasks 7 and 8.

**Spec deviation:** the spec's error table mentions asserting when `measure*` runs before `mount`. This API has no separate `mount` step; `measureStream` and `measureChain` throw `StateError` when the transcript has no stream target instead. The remaining error rows (partial result + rethrow, idempotent `finish`, parent-directory creation, bad env fallback note) are implemented.

**Known risk:** `find.textContaining` in the harness test depends on the markdown renderer producing a `Text`/`RichText` with that substring. If it does not, switch the assertion to `find.byType(SessionHistoryThread)` and assert the runtime is attached; the harness itself is still exercised by every bench test.
