import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

void main() {
  test('forText uses bus prefix for doorbell notices', () {
    const notice =
        '[teammate-bus] You have unread teammate messages — call read_messages';
    expect(TuiAutomationNeedle.forText(notice), notice.substring(0, 40));
  });

  test('forText keeps short CJK landing text whole', () {
    const landing = '和你的队员打个招呼吧';
    expect(TuiAutomationNeedle.forText(landing), landing);
  });

  test('forText uses tail for long free-form text', () {
    final long = 'a' * 50 + 'UNIQUE_TAIL';
    expect(TuiAutomationNeedle.forText(long), endsWith('UNIQUE_TAIL'));
    expect(TuiAutomationNeedle.forText(long).length, 40);
  });

  test('forText flattens newlines so multiline paste tails can grid-ACK', () {
    const jsonTail = '''
         }
        }
      }
    }
  ]
}''';
    final needle = TuiAutomationNeedle.forText('prefix$jsonTail');
    expect(needle.contains('\n'), isFalse);
    expect(needle.contains('\r'), isFalse);
    expect(needle, contains('}'));
    expect(
      needle.length,
      lessThanOrEqualTo(TuiAutomationNeedle.maxNeedleChars),
    );
  });

  test('collapsedPasteNeedle extracts Claude Code paste chrome', () {
    expect(
      TuiAutomationNeedle.collapsedPasteNeedle('❯ [Pasted text #3 +17 lines]'),
      '[Pasted text #3 +17 lines]',
    );
  });

  test('collapsedPasteNeedle accepts singular line', () {
    expect(
      TuiAutomationNeedle.collapsedPasteNeedle('[Pasted text #1 +1 line]'),
      '[Pasted text #1 +1 line]',
    );
  });

  test('collapsedPasteNeedle extracts opencode paste chrome', () {
    expect(
      TuiAutomationNeedle.collapsedPasteNeedle(
        '┃  [Pasted ~152 lines] ~152 lines]',
      ),
      '[Pasted ~152 lines]',
    );
  });

  test('collapsedPasteNeedle accepts singular line for opencode', () {
    expect(
      TuiAutomationNeedle.collapsedPasteNeedle('[Pasted ~1 line]'),
      '[Pasted ~1 line]',
    );
  });

  test('collapsedPasteNeedle extracts Codex paste chrome', () {
    expect(
      TuiAutomationNeedle.collapsedPasteNeedle(
        '› [Pasted Content 29390 chars]',
      ),
      '[Pasted Content 29390 chars]',
    );
  });

  test('collapsedPasteNeedle returns null when absent', () {
    expect(TuiAutomationNeedle.collapsedPasteNeedle('❯ hello world'), isNull);
  });
}
