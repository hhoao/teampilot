import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/theme/app_spacing.dart';
import 'package:teampilot/theme/app_theme.dart';
import 'package:teampilot/theme/app_typography_scale.dart';

void main() {
  test('text theme font sizes scale with the text-size (typography) scale', () {
    final std = buildDarkTheme(null, AppTypographyScale.standard);
    final comfy = buildDarkTheme(null, AppTypographyScale.comfortable);

    expect(
      comfy.textTheme.bodyMedium!.fontSize!,
      greaterThan(std.textTheme.bodyMedium!.fontSize!),
    );
  });

  test('button label role (labelLarge) scales with the text-size scale', () {
    final std = buildDarkTheme(null, AppTypographyScale.standard);
    final comfy = buildDarkTheme(null, AppTypographyScale.comfortable);

    // M3 TextButton/OutlinedButton/FilledButton use labelLarge.
    expect(
      comfy.textTheme.labelLarge!.fontSize!,
      greaterThan(std.textTheme.labelLarge!.fontSize!),
    );
  });

  test('tooltip text style scales with the text-size scale', () {
    final std = buildDarkTheme(null, AppTypographyScale.standard);
    final comfy = buildDarkTheme(null, AppTypographyScale.comfortable);

    expect(
      comfy.tooltipTheme.textStyle!.fontSize!,
      greaterThan(std.tooltipTheme.textStyle!.fontSize!),
    );
    expect(
      comfy.tooltipTheme.textStyle!.fontSize,
      comfy.textTheme.bodyMedium!.fontSize,
    );
  });

  test('list tile subtitle style scales with the text-size scale', () {
    final std = buildDarkTheme(null, AppTypographyScale.standard);
    final comfy = buildDarkTheme(null, AppTypographyScale.comfortable);

    expect(
      comfy.listTileTheme.subtitleTextStyle!.fontSize!,
      greaterThan(std.listTileTheme.subtitleTextStyle!.fontSize!),
    );
    expect(std.listTileTheme.dense, isFalse);
  });

  testWidgets('ListTile subtitle uses theme size, not dense 12px override', (
    tester,
  ) async {
    final std = buildDarkTheme(null, AppTypographyScale.standard);
    final comfy = buildDarkTheme(null, AppTypographyScale.comfortable);

    Future<double> subtitleFontSize(ThemeData theme) async {
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(theme.listTileTheme.subtitleTextStyle?.fontSize),
          theme: theme,
          home: const Scaffold(
            body: ListTile(title: Text('Title'), subtitle: Text('Subtitle')),
          ),
        ),
      );
      return DefaultTextStyle.of(
        tester.element(find.text('Subtitle')),
      ).style.fontSize!;
    }

    final stdSize = await subtitleFontSize(std);
    final comfySize = await subtitleFontSize(comfy);
    expect(comfySize, greaterThan(stdSize));
    expect(stdSize, std.listTileTheme.subtitleTextStyle!.fontSize);
    expect(comfySize, comfy.listTileTheme.subtitleTextStyle!.fontSize);
  });

  test('spacing tokens are fixed (independent of the text-size scale)', () {
    // Text size scales fonts only; padding does not follow it (the whole-UI
    // UiZoom is the knob that scales spacing). Material ThemeData no longer
    // carries a spacing ThemeExtension — layout spacing lives on TpTheme.
    final std = TpSpacing.fromScale(1.0);
    final comfyText = AppTypographyScale.comfortable.multiplier;
    expect(std.md, TpSpacing.mdBase);
    expect(comfyText, greaterThan(1.0));
  });

  test('icon theme scales 1:1 with the in-app text-size preset', () {
    final std = buildDarkTheme(null, AppTypographyScale.standard);
    final comfy = buildDarkTheme(null, AppTypographyScale.comfortable);

    final stdIconMult = TpIconSizes.resolveIconMultiplier(
      effectiveTextMultiplier: 1.0,
      textBaseline: 1.0,
    );
    expect(std.iconTheme.size, TpIconSizes.mdBase * stdIconMult);
    expect(
      comfy.iconTheme.size! / std.iconTheme.size!,
      AppTypographyScale.comfortable.multiplier,
    );
  });

  testWidgets('context.uiScale is fixed at 1.0 (spacing is not text-scaled)', (
    tester,
  ) async {
    late double captured;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(null, AppTypographyScale.comfortable),
        home: TpTheme(
          data: TpThemeData.fromColorScheme(
            ColorScheme.fromSeed(seedColor: const Color(0xFFD4A06A)),
            scale: 1.0,
            controlScale: AppTypographyScale.comfortable.multiplier,
          ),
          child: Builder(
            builder: (context) {
              captured = context.uiScale;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(captured, 1.0);
  });
}
