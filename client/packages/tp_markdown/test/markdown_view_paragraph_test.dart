import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tp_markdown/tp_markdown.dart';

String _textSpanPlainText(InlineSpan span) {
  if (span is TextSpan) {
    if (span.text != null) return span.text!;
    return (span.children ?? [])
        .map(_textSpanPlainText)
        .join();
  }
  return '';
}

bool _richTextContains(Text widget, String needle) {
  final span = widget.textSpan;
  if (span == null) return false;
  return _textSpanPlainText(span).contains(needle);
}

void main() {
  testWidgets('consecutive paragraphs merge into one Text.rich', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownView(
            document: const MarkdownDocument(
              blocks: [
                ParagraphBlock(runs: [TextRun('First paragraph')]),
                ParagraphBlock(runs: [TextRun('Second paragraph')]),
              ],
            ),
            tokens: MarkdownTokens.test(),
          ),
        ),
      ),
    );

    final richTexts = tester
        .widgetList<Text>(find.byType(Text))
        .where((t) => t.textSpan != null)
        .toList();
    expect(richTexts, hasLength(1));
    expect(_richTextContains(richTexts.single, 'First paragraph'), isTrue);
    expect(_richTextContains(richTexts.single, 'Second paragraph'), isTrue);
  });

  testWidgets('heading between paragraphs stays separate', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownView(
            document: const MarkdownDocument(
              blocks: [
                ParagraphBlock(runs: [TextRun('Intro')]),
                HeadingBlock(level: 2, runs: [TextRun('Title')]),
                ParagraphBlock(runs: [TextRun('More')]),
              ],
            ),
            tokens: MarkdownTokens.test(),
          ),
        ),
      ),
    );

    final richTexts = tester
        .widgetList<Text>(find.byType(Text))
        .where((t) => t.textSpan != null)
        .toList();
    expect(richTexts, hasLength(3));

    final intro = richTexts.firstWhere((t) => _richTextContains(t, 'Intro'));
    expect(_richTextContains(intro, 'Title'), isFalse);
    expect(_richTextContains(intro, 'More'), isFalse);

    final heading = richTexts.firstWhere((t) => _richTextContains(t, 'Title'));
    expect(_richTextContains(heading, 'Intro'), isFalse);
    expect(_richTextContains(heading, 'More'), isFalse);
  });

  testWidgets('merged paragraphs skip paragraph margin SizedBox', (tester) async {
    const paragraphGap = 17.0;
    final tokens = MarkdownTokens.test(
      paragraphMargin: const EdgeInsets.only(bottom: paragraphGap),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownView(
            document: const MarkdownDocument(
              blocks: [
                ParagraphBlock(runs: [TextRun('One')]),
                ParagraphBlock(runs: [TextRun('Two')]),
              ],
            ),
            tokens: tokens,
          ),
        ),
      ),
    );

    final sizedBoxHeights = tester
        .widgetList<SizedBox>(find.byType(SizedBox))
        .map((s) => s.height)
        .whereType<double>()
        .toList();
    expect(sizedBoxHeights, isNot(contains(paragraphGap)));

    final richTexts = tester
        .widgetList<Text>(find.byType(Text))
        .where((t) => t.textSpan != null)
        .toList();
    expect(richTexts, hasLength(1));
    final root = richTexts.single.textSpan! as TextSpan;
    final children = root.children ?? const <InlineSpan>[];
    final blankLine = children.firstWhere(
      (span) => span is TextSpan && span.text == '\n\n',
    ) as TextSpan;
    final fontSize = tokens.body.fontSize ?? 14.0;
    expect(blankLine.style?.height, closeTo(paragraphGap / fontSize, 0.001));
  });

  testWidgets('paragraph then code uses collapsed margin SizedBox', (
    tester,
  ) async {
    const paragraphBottom = 15.0;
    const codeTop = 22.0;
    const expectedGap = 22.0;
    final tokens = MarkdownTokens.test(
      paragraphMargin: const EdgeInsets.only(bottom: paragraphBottom),
      codeMargin: const EdgeInsets.only(top: codeTop),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownView(
            document: const MarkdownDocument(
              blocks: [
                ParagraphBlock(runs: [TextRun('Body')]),
                CodeBlock(text: 'fn main() {}'),
              ],
            ),
            tokens: tokens,
          ),
        ),
      ),
    );

    final sizedBoxHeights = tester
        .widgetList<SizedBox>(find.byType(SizedBox))
        .map((s) => s.height)
        .whereType<double>()
        .toList();
    expect(sizedBoxHeights, contains(expectedGap));
  });

  testWidgets('heading uses token heading style in Text.rich', (tester) async {
    final tokens = MarkdownTokens.test();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownView(
            document: const MarkdownDocument(
              blocks: [
                HeadingBlock(level: 2, runs: [TextRun('Section')]),
              ],
            ),
            tokens: tokens,
          ),
        ),
      ),
    );

    final richTexts = tester
        .widgetList<Text>(find.byType(Text))
        .where((t) => t.textSpan != null)
        .toList();
    expect(richTexts, hasLength(1));
    expect(richTexts.single.textSpan?.style?.fontSize, tokens.h2.fontSize);
  });

  testWidgets('link tap calls onLinkTap resolver', (tester) async {
    String? tappedHref;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownView(
            document: const MarkdownDocument(
              blocks: [
                ParagraphBlock(
                  runs: [
                    LinkRun(
                      url: 'https://example.com',
                      children: [TextRun('docs')],
                    ),
                  ],
                ),
              ],
            ),
            tokens: MarkdownTokens.test(),
            resolvers: MarkdownResolvers(
              onLinkTap: (href) => tappedHref = href,
            ),
          ),
        ),
      ),
    );

    // Paragraph is link-only so the RichText center hits the recognizer.
    await tester.tap(find.byType(RichText));
    await tester.pump();
    expect(tappedHref, 'https://example.com');
  });

  testWidgets('links stay TextSpan so SelectionArea selection stays continuous', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SelectionArea(
            child: MarkdownView(
              document: const MarkdownDocument(
                blocks: [
                  ParagraphBlock(
                    runs: [
                      TextRun('before '),
                      LinkRun(
                        url: 'https://example.com',
                        children: [TextRun('link')],
                      ),
                      TextRun(' after'),
                    ],
                  ),
                ],
              ),
              tokens: MarkdownTokens.test(),
              resolvers: MarkdownResolvers(onLinkTap: (_) {}),
            ),
          ),
        ),
      ),
    );

    // WidgetSpan links punch holes in SelectionArea; TextSpan keeps one geometry.
    final rich = tester.widget<RichText>(find.byType(RichText).first);
    var sawWidgetSpan = false;
    var sawLinkSpan = false;
    void walk(InlineSpan span) {
      if (span is WidgetSpan) {
        sawWidgetSpan = true;
        return;
      }
      if (span is TextSpan) {
        if (span.mouseCursor == SystemMouseCursors.click &&
            span.recognizer != null) {
          sawLinkSpan = true;
        }
        for (final child in span.children ?? const <InlineSpan>[]) {
          walk(child);
        }
      }
    }

    walk(rich.text);
    expect(sawWidgetSpan, isFalse);
    expect(sawLinkSpan, isTrue);
  });

  testWidgets('block with horizontal margin is padded', (tester) async {
    final tokens = MarkdownTokens.test(
      paragraphMargin: const EdgeInsets.only(left: 12, right: 8, bottom: 16),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownView(
            document: const MarkdownDocument(
              blocks: [
                ParagraphBlock(runs: [TextRun('Hello')]),
              ],
            ),
            tokens: tokens,
          ),
        ),
      ),
    );

    final padding = tester
        .widgetList<Padding>(find.byType(Padding))
        .map((p) => p.padding)
        .whereType<EdgeInsets>()
        .where(
          (e) =>
              e.left == 12 && e.right == 8 && e.top == 0 && e.bottom == 0,
        );
    expect(padding, isNotEmpty);
  });

  testWidgets('tappable link uses click mouse cursor under SelectionArea', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SelectionArea(
            child: MarkdownView(
              document: const MarkdownDocument(
                blocks: [
                  ParagraphBlock(
                    runs: [
                      LinkRun(
                        url: 'https://example.com',
                        children: [TextRun('docs')],
                      ),
                    ],
                  ),
                ],
              ),
              tokens: MarkdownTokens.test(),
              resolvers: MarkdownResolvers(onLinkTap: (_) {}),
            ),
          ),
        ),
      ),
    );

    await tester.pump();

    // Assert the span declares click cursor (SelectionArea may still show an
    // I-beam at runtime; continuous selection requires TextSpan links).
    final rich = tester.widget<RichText>(find.byType(RichText).first);
    var sawClickCursor = false;
    void walk(InlineSpan span) {
      if (span is TextSpan) {
        if (span.mouseCursor == SystemMouseCursors.click) {
          sawClickCursor = true;
        }
        for (final child in span.children ?? const <InlineSpan>[]) {
          walk(child);
        }
      }
    }

    walk(rich.text);
    expect(sawClickCursor, isTrue);
  });
}
