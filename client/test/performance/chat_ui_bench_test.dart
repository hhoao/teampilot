@Tags(['performance'])
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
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
    try {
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
    } finally {
      // Write whatever completed so a thrown scenario still leaves a partial
      // artifact. finish() is idempotent, so this is the only writer.
      final report = bench.finish(extraNotes: env.notes);
      // Real file IO cannot complete inside the fake-async zone a widget test
      // runs in, so the write has to go through runAsync.
      final file = await tester.runAsync(() => report.write(path: out));
      report.printSummary();
      if (file != null) {
        debugPrint('wrote ${file.path}');
      }
    }
  });
}
