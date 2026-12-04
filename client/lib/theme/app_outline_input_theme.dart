import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import 'app_typography_scale.dart';
import 'workspace_surface_layers.dart';

/// Fills null [TextStyle.fontSize] from [AppTypographyScale]; keeps explicit
/// sizes (e.g. from Google Fonts).
TextTheme materializeM3TextThemeSizes(
  TextTheme textTheme, {
  AppTypographyScale scale = AppTypographyScale.standard,
}) {
  final sizes = AppTypographyTheme.fromScale(scale);
  TextStyle resolve(TextStyle? style, double fallback) {
    final base = style ?? const TextStyle();
    if (base.fontSize != null) {
      return base.inherit
          ? base.copyWith(
              inherit: false,
              textBaseline: base.textBaseline ?? TextBaseline.alphabetic,
            )
          : base;
    }
    return base.copyWith(
      fontSize: fallback,
      inherit: false,
      textBaseline: base.textBaseline ?? TextBaseline.alphabetic,
    );
  }

  return textTheme.copyWith(
    headlineSmall: resolve(textTheme.headlineSmall, sizes.headlineSmall),
    titleLarge: resolve(textTheme.titleLarge, sizes.titleLarge),
    titleMedium: resolve(textTheme.titleMedium, sizes.titleMedium),
    titleSmall: resolve(textTheme.titleSmall, sizes.titleSmall),
    bodyLarge: resolve(textTheme.bodyLarge, sizes.bodyLarge),
    bodyMedium: resolve(textTheme.bodyMedium, sizes.bodyMedium),
    bodySmall: resolve(textTheme.bodySmall, sizes.bodySmall),
    // labelLarge: M3 button labels (TextButton/OutlinedButton/FilledButton).
    labelLarge: resolve(textTheme.labelLarge, scale.labelLarge),
    labelMedium: resolve(textTheme.labelMedium, sizes.labelMedium),
    labelSmall: resolve(textTheme.labelSmall, sizes.labelSmall),
  );
}

/// Ensures [style] has [TextStyle.fontSize] so M3 hint merge can override
/// [TextTheme.bodyLarge] (color-only theme hints keep the large size).
TextStyle withResolvedFontSize(
  TextStyle style, {
  TextStyle? sizeFrom,
  double? fallback,
  AppTypographyScale scale = AppTypographyScale.standard,
}) {
  final resolvedFallback =
      fallback ?? AppTypographyTheme.fromScale(scale).bodySmall;
  final size = style.fontSize ?? sizeFrom?.fontSize ?? resolvedFallback;
  return style.copyWith(
    fontSize: size,
    inherit: false,
    textBaseline:
        style.textBaseline ?? sizeFrom?.textBaseline ?? TextBaseline.alphabetic,
  );
}

/// M3 [TextField] typed text uses [TextTheme.bodyLarge]. Remap to [bodyMedium]
/// (or pass [inputTextStyle]) so size follows the text scale, not a literal.
TextTheme applyAppInputTextStyles(
  TextTheme textTheme, {
  TextStyle? inputTextStyle,
}) {
  final inputText =
      inputTextStyle ??
      textTheme.bodyMedium ??
      textTheme.bodySmall ??
      textTheme.bodyLarge!;
  return textTheme.copyWith(bodyLarge: inputText.copyWith(height: 1.25));
}

/// Typed text style for a [TextField] when a widget needs an explicit [TextField.style].
TextStyle appTextFieldStyle(TextTheme textTheme) {
  return textTheme.bodyLarge ?? textTheme.bodyMedium ?? const TextStyle();
}

/// Content insets for an outline input whose box is forced to [height].
///
/// [InputDecorator] lays its text out from the top using the content padding,
/// and the box is then forced to [height]. Any slack below the text is dead
/// space, so the typed text, hint, and suffix ride half of it above the box
/// centre. Sizing the padding to fill [height] keeps them optically centred.
EdgeInsets appOutlineInputPadding({
  required double height,
  required TextTheme textTheme,
  required TpControlMetrics control,
}) {
  final inputStyle = textTheme.bodyLarge ?? textTheme.bodyMedium;
  final lineHeight =
      (inputStyle?.fontSize ?? 14) * (inputStyle?.height ?? 1.25);
  // InputDecorator adds the visual density inset to its content height.
  final densityInset = VisualDensity.compact.baseSizeAdjustment.dy;
  return EdgeInsets.symmetric(
    horizontal: control.input.horizontalPadding,
    vertical: (height - lineHeight - densityInset) / 2,
  );
}

/// Global [InputDecorationThemeData] for workspace text fields and dropdowns.
InputDecorationThemeData buildAppOutlineInputDecorationTheme({
  required ColorScheme colorScheme,
  required TextTheme textTheme,
  required TpControlMetrics control,
  double? borderRadius,
}) {
  final outline = colorScheme.outlineVariant;
  final radius = BorderRadius.circular(borderRadius ?? control.radius);

  OutlineInputBorder outlineBorder(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: color, width: width),
      );

  final hintColor = colorScheme.onSurfaceVariant.withValues(alpha: 0.72);
  final labelColor = colorScheme.onSurfaceVariant.withValues(alpha: 0.9);
  final hintBase = textTheme.bodyMedium ?? textTheme.bodyLarge!;
  final hintStyle = withResolvedFontSize(
    hintBase.copyWith(
      color: hintColor,
      height: 1.25,
      fontWeight: FontWeight.w400,
    ),
    sizeFrom: textTheme.bodySmall ?? textTheme.bodyMedium,
    fallback: AppTypographyScale.standard.bodySmall,
  );

  return InputDecorationThemeData(
    filled: true,
    fillColor: colorScheme.workspaceCard,
    isDense: true,
    // Match button geometry density so outline height agrees with the
    // shared track (ThemeData.compact alone shrinks decorator contentHeight).
    visualDensity: VisualDensity.compact,
    // Input height stays on [control.input] (32), independent of button medium
    // ([TpControlMetrics.heightBase]); the padding must fill that height or the
    // text sits high inside the pill.
    contentPadding: appOutlineInputPadding(
      height: control.input.height,
      textTheme: textTheme,
      control: control,
    ),
    constraints: BoxConstraints.tightFor(height: control.input.height),
    hintStyle: hintStyle,
    labelStyle: textTheme.bodyMedium?.copyWith(color: labelColor),
    // Color-only vs [labelStyle]: InputDecorator animates with
    // AnimatedDefaultTextStyle; a weight/size change forces CJK reshape on
    // focus and stalls the float animation (~1s on Noto Sans SC).
    floatingLabelStyle: textTheme.bodyMedium?.copyWith(
      color: colorScheme.primary,
    ),
    border: outlineBorder(outline),
    enabledBorder: outlineBorder(outline),
    focusedBorder: outlineBorder(colorScheme.primary, 1.5),
    errorBorder: outlineBorder(colorScheme.error),
    focusedErrorBorder: outlineBorder(colorScheme.error, 1.5),
    disabledBorder: outlineBorder(outline.withValues(alpha: 0.38)),
    floatingLabelBehavior: FloatingLabelBehavior.auto,
  );
}
