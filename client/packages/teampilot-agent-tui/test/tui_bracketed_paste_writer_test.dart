import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

void main() {
  test(
    'pasteText writes bracketed paste and submitCr writes standalone CR',
    () async {
      final channel = InMemoryByteChannel();
      final writer = TuiBracketedPasteWriter(channel);

      expect(
        await writer.pasteText('hello team'),
        TuiInputCommandResult.written,
      );
      expect(await writer.submitCr(), TuiInputCommandResult.written);

      expect(_texts(channel), ['\x1b[200~hello team\x1b[201~', '\r']);
    },
  );

  test('pasteText chunks large payloads without losing bytes', () async {
    final channel = InMemoryByteChannel();
    final writer = TuiBracketedPasteWriter(channel);
    final body = 'x' * (TuiBracketedPasteWriter.ptyWriteChunkChars + 50);

    await writer.pasteText(body);

    expect(channel.written.length, greaterThan(1));
    expect(_texts(channel).first, startsWith('\x1b[200~'));
    expect(_texts(channel).last, endsWith('\x1b[201~'));
    expect(_texts(channel).join(), '\x1b[200~$body\x1b[201~');
  });

  test('pasteText never splits a non-BMP rune across chunks', () async {
    final channel = InMemoryByteChannel();
    final writer = TuiBracketedPasteWriter(channel);
    final body = '😀' * (TuiBracketedPasteWriter.ptyWriteChunkChars + 50);

    await writer.pasteText(body);

    expect(channel.written.length, greaterThan(1));
    expect(_texts(channel).join(), '\x1b[200~$body\x1b[201~');
    expect(_texts(channel).join(), isNot(contains('\uFFFD')));
  });

  test('confirmation during staged clear fences every later Ctrl-U', () async {
    final channel = InMemoryByteChannel();
    var confirmed = false;
    final writer = TuiBracketedPasteWriter(
      channel,
      onWrite: (_) {
        confirmed = true;
      },
    );

    await writer.clearStagedInput(canExecute: () => !confirmed, killLines: 3);

    expect(_texts(channel), ['\x15']);
  });

  test('confirmation before queued staged clear drops every Ctrl-U', () async {
    final channel = InMemoryByteChannel();
    final writer = TuiBracketedPasteWriter(channel);
    var confirmed = true;

    await writer.clearStagedInput(canExecute: () => !confirmed, killLines: 3);

    expect(channel.written, isEmpty);
  });

  test('confirmation before queued CR drops it', () async {
    final channel = InMemoryByteChannel();
    final writer = TuiBracketedPasteWriter(channel);
    var confirmed = false;

    expect(
      await writer.submitCr(canExecute: () => true),
      TuiInputCommandResult.written,
    );
    final queued = writer.submitCr(canExecute: () => !confirmed);
    confirmed = true;

    expect(await queued, TuiInputCommandResult.dropped);
    expect(_texts(channel), ['\r']);
  });

  test(
    'interrupt plan writes steps in order with the configured gap',
    () async {
      final channel = InMemoryByteChannel();
      final writer = TuiBracketedPasteWriter(channel);
      final stopwatch = Stopwatch()..start();

      await writer.writeInterrupt(
        const TuiInterruptPlan(
          steps: ['\x1b', '\x03'],
          gapBetweenSteps: Duration(milliseconds: 20),
        ),
      );
      stopwatch.stop();

      expect(_texts(channel), ['\x1b', '\x03']);
      expect(stopwatch.elapsedMilliseconds, greaterThanOrEqualTo(20));
    },
  );
}

List<String> _texts(InMemoryByteChannel channel) =>
    channel.written.map((bytes) => utf8.decode(bytes)).toList();
