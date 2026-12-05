import 'dart:convert';

import 'package:tp_markdown/tp_markdown.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stand-in widget for widget-level image resolvers (e.g. flutter_svg).
class _MarkerImage extends StatelessWidget {
  const _MarkerImage();

  @override
  Widget build(BuildContext context) => const SizedBox(width: 20, height: 20);
}

void main() {
  final testImage = MemoryImage(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
    ),
  );
  testWidgets('ImageBlock with resolveImage shows Image widget', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownView(
            document: const MarkdownDocument(
              blocks: [ImageBlock(src: 'test.png', alt: 'Test')],
            ),
            tokens: MarkdownTokens.test(),
            resolvers: MarkdownResolvers(
              resolveImage: (src) => src == 'test.png' ? testImage : null,
            ),
          ),
        ),
      ),
    );

    expect(find.byType(Image), findsOneWidget);
    expect(tester.widget<Image>(find.byType(Image)).image, testImage);
  });

  testWidgets('ImageBlock caps to available width without forcing upscale', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            child: MarkdownView(
              document: const MarkdownDocument(
                blocks: [ImageBlock(src: 'test.png', alt: 'Test')],
              ),
              tokens: MarkdownTokens.test(),
              resolvers: MarkdownResolvers(
                resolveImage: (src) => src == 'test.png' ? testImage : null,
              ),
            ),
          ),
        ),
      ),
    );

    final box = tester.widget<ConstrainedBox>(
      find.descendant(
        of: find.byType(MarkdownView),
        matching: find.byType(ConstrainedBox),
      ),
    );
    expect(box.constraints.maxWidth, 400);
    expect(tester.getSize(find.byType(Image)).width, lessThanOrEqualTo(400));
  });

  testWidgets('ImageBlock without resolver shows icon and alt placeholder',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownView(
            document: const MarkdownDocument(
              blocks: [ImageBlock(src: 'missing.png', alt: 'Alt text')],
            ),
            tokens: MarkdownTokens.test(),
          ),
        ),
      ),
    );

    expect(find.byType(Image), findsNothing);
    expect(find.byIcon(Icons.image_outlined), findsOneWidget);
    expect(find.text('Alt text'), findsOneWidget);
  });

  testWidgets('RawLiteral shows source markdown as monospace text',
      (tester) async {
    const raw = '<div>unsafe</div>';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownView(
            document: const MarkdownDocument(
              blocks: [RawLiteralBlock(rawMarkdown: raw)],
            ),
            tokens: MarkdownTokens.test(),
          ),
        ),
      ),
    );

    expect(find.text(raw), findsOneWidget);
    expect(find.byType(SelectableText), findsOneWidget);
  });

  testWidgets('buildImageWidget renders widget for block image', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownView(
            document: const MarkdownDocument(
              blocks: [ImageBlock(src: 'badge.svg', alt: 'Badge')],
            ),
            tokens: MarkdownTokens.test(),
            resolvers: MarkdownResolvers(
              buildImageWidget: (src, {required inline, required inlineHeight}) =>
                  src == 'badge.svg' ? const _MarkerImage() : null,
            ),
          ),
        ),
      ),
    );

    expect(find.byType(_MarkerImage), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    // Block widget images cap to available width like provider images.
    final box = tester.widget<ConstrainedBox>(
      find.descendant(
        of: find.byType(MarkdownView),
        matching: find.byType(ConstrainedBox),
      ),
    );
    expect(box.constraints.maxWidth, 800);
  });

  testWidgets('inline buildImageWidget receives inline metrics', (
    tester,
  ) async {
    bool? seenInline;
    double? seenHeight;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownView(
            document: const MarkdownDocument(
              blocks: [
                ParagraphBlock(runs: [ImageRun(src: 'badge.svg')]),
              ],
            ),
            tokens: MarkdownTokens.test(),
            resolvers: MarkdownResolvers(
              buildImageWidget: (src, {required inline, required inlineHeight}) {
                seenInline = inline;
                seenHeight = inlineHeight;
                return const _MarkerImage();
              },
            ),
          ),
        ),
      ),
    );

    expect(seenInline, isTrue);
    expect(seenHeight, closeTo(14 * 1.4, 0.01));
    expect(find.byType(_MarkerImage), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('buildImageWidget null falls back to placeholder', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownView(
            document: const MarkdownDocument(
              blocks: [ImageBlock(src: 'badge.svg', alt: 'Badge')],
            ),
            tokens: MarkdownTokens.test(),
            resolvers: MarkdownResolvers(buildImageWidget: (_, {required inline, required inlineHeight}) => null),
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.image_outlined), findsOneWidget);
    expect(find.text('Badge'), findsOneWidget);
  });

  testWidgets('GFM fixture document renders via MarkdownView only', (
    tester,
  ) async {
    const source = '''
# Heading

A paragraph with **bold**.

- list item

```dart
void main() {}
```

| H | V |
| - | - |
| a | b |

![alt](img.png)

<div>raw html</div>
''';

    final doc = compileMarkdown(source);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownView(
            document: doc,
            tokens: MarkdownTokens.test(),
            resolvers: MarkdownResolvers(
              resolveImage: (_) => testImage,
            ),
          ),
        ),
      ),
    );

    expect(find.byType(MarkdownView), findsOneWidget);
  });
}
