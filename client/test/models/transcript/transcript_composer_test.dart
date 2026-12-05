import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/transcript/transcript_anchor.dart';
import 'package:teampilot/models/transcript/transcript_composer.dart';
import 'package:teampilot/models/transcript/transcript_overlay.dart';

AiMessage _user(String id) =>
    AiMessage(id: id, role: AiRole.user, parts: [AiTextPart(text: id)]);
AiMessage _assistant(String id) =>
    AiMessage(id: id, role: AiRole.assistant, parts: [AiTextPart(text: id)]);

BlockEntry _block(String id) => BlockEntry(id: id, kind: 'test');

void main() {
  test('top and tail overlays wrap history; order breaks ties', () {
    final entries = const TranscriptComposer().compose(
      history: [
        MessageEntry(_user('u0')),
        MessageEntry(_assistant('a0')),
      ],
      overlays: [
        TranscriptOverlay(
          entry: _block('tail-2'),
          anchor: const TranscriptTailAnchor(),
          order: 2,
        ),
        TranscriptOverlay(
          entry: _block('top'),
          anchor: const TranscriptTopAnchor(),
        ),
        TranscriptOverlay(
          entry: _block('tail-1'),
          anchor: const TranscriptTailAnchor(),
          order: 1,
        ),
      ],
    );
    expect(entries.map((e) => e.id), ['top', 'u0', 'a0', 'tail-1', 'tail-2']);
  });

  test('before/after resolve against history, missing ids fall back to tail', () {
    final entries = const TranscriptComposer().compose(
      history: [
        MessageEntry(_user('u0')),
        MessageEntry(_assistant('a0')),
      ],
      overlays: [
        TranscriptOverlay(
          entry: _block('before-a0'),
          anchor: const TranscriptBeforeAnchor('a0'),
        ),
        TranscriptOverlay(
          entry: _block('after-u0'),
          anchor: const TranscriptAfterAnchor('u0'),
        ),
        TranscriptOverlay(
          entry: _block('missing'),
          anchor: const TranscriptBeforeAnchor('nope'),
        ),
      ],
    );
    expect(
      entries.map((e) => e.id),
      ['u0', 'after-u0', 'before-a0', 'a0', 'missing'],
    );
  });

  test('empty overlays returns the history instance unchanged', () {
    final history = [MessageEntry(_user('u0'))];
    final entries = const TranscriptComposer().compose(
      history: history,
      overlays: const [],
    );
    expect(identical(entries, history), isTrue);
  });
}
