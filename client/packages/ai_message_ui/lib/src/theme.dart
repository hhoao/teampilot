import 'package:material_ui/material_ui.dart';

import 'package:tp_markdown/tp_markdown.dart';

/// Content padding inside the user bubble. The collapsed mask (fade + chevron)
/// is edge-to-edge (flush) while regular content keeps this padding.
const EdgeInsets kUserBubbleContentPadding = EdgeInsets.fromLTRB(
  24,
  12,
  24,
  12,
);

/// Drop extra line-height above the first line and below the last so
/// [kUserBubbleContentPadding] is the optical inset. Wrapped lines keep
/// [MarkdownTokens.body] height between them.
const TextHeightBehavior kUserBubbleTextHeightBehavior = TextHeightBehavior(
  applyHeightToFirstAscent: false,
  applyHeightToLastDescent: false,
);

/// Max width for a user message bubble (content + padding), independent of
/// thread/column width. Narrow threads still clamp via action-bar reserve.
const double kUserBubbleMaxWidth = 800;

/// Theme tokens aligned with assistant-ui Thread / Message / ToolFallback.
///
/// Hosts **must** supply [markdown] from their warmup-aligned typography
/// (TeamPilot: [buildAppMarkdownTokens]). Package tests use
/// [AiMessageTheme.test].
@immutable
class AiMessageTheme extends ThemeExtension<AiMessageTheme> {
  const AiMessageTheme({
    required this.markdown,
    this.userBubbleColor,
    this.userBubbleForeground,
    this.mutedSurface,
    this.toolTriggerColor,
    this.toolSuccessColor,
    this.toolPanelColor,
    this.reasoningBorderColor,
    this.messageSpacing = 24,
    this.partSpacing = 8,
    this.userBubbleRadius = 12,
    this.userBubbleMaxWidth = kUserBubbleMaxWidth,
    this.panelRadius = 8,
    this.codeBlockRadius = 12,
    // assistant-ui: --thread-max-width 44rem ≈ 704
    this.threadMaxWidth = 704,
    this.threadHorizontalPadding = 16,
    this.threadTopPadding = 48,
    this.threadBottomPadding = 24,
    this.userMessageTopInset = 8,
    this.cotExpandReasoningOnOpen = false,
    this.cotExpandToolsOnOpen = false,
    this.cotExpandLatestOnOpen = true,
  });

  /// Product / test fixture with [MarkdownTokens.test] typography.
  factory AiMessageTheme.test({
    ColorScheme? scheme,
    Color? userBubbleColor,
    Color? userBubbleForeground,
    Color? mutedSurface,
    Color? toolTriggerColor,
    Color? toolSuccessColor,
    Color? toolPanelColor,
    Color? reasoningBorderColor,
    double messageSpacing = 24,
    double partSpacing = 8,
    double userBubbleRadius = 12,
    double userBubbleMaxWidth = kUserBubbleMaxWidth,
    double panelRadius = 8,
    double codeBlockRadius = 12,
    double threadMaxWidth = 704,
    double threadHorizontalPadding = 16,
    double threadTopPadding = 48,
    double threadBottomPadding = 24,
    double userMessageTopInset = 8,
    bool cotExpandReasoningOnOpen = false,
    bool cotExpandToolsOnOpen = false,
    bool cotExpandLatestOnOpen = true,
  }) {
    return AiMessageTheme(
      markdown: MarkdownTokens.test(
        scheme: scheme,
        codeBlockRadius: codeBlockRadius,
      ),
      userBubbleColor: userBubbleColor,
      userBubbleForeground: userBubbleForeground,
      mutedSurface: mutedSurface,
      toolTriggerColor: toolTriggerColor,
      toolSuccessColor: toolSuccessColor,
      toolPanelColor: toolPanelColor,
      reasoningBorderColor: reasoningBorderColor,
      messageSpacing: messageSpacing,
      partSpacing: partSpacing,
      userBubbleRadius: userBubbleRadius,
      userBubbleMaxWidth: userBubbleMaxWidth,
      panelRadius: panelRadius,
      codeBlockRadius: codeBlockRadius,
      threadMaxWidth: threadMaxWidth,
      threadHorizontalPadding: threadHorizontalPadding,
      threadTopPadding: threadTopPadding,
      threadBottomPadding: threadBottomPadding,
      userMessageTopInset: userMessageTopInset,
      cotExpandReasoningOnOpen: cotExpandReasoningOnOpen,
      cotExpandToolsOnOpen: cotExpandToolsOnOpen,
      cotExpandLatestOnOpen: cotExpandLatestOnOpen,
    );
  }

  /// Single source for markdown typography + spacing tokens.
  final MarkdownTokens markdown;

  final Color? userBubbleColor;
  final Color? userBubbleForeground;
  final Color? mutedSurface;
  final Color? toolTriggerColor;
  final Color? toolSuccessColor;
  final Color? toolPanelColor;
  final Color? reasoningBorderColor;

  final double messageSpacing;
  final double partSpacing;
  final double userBubbleRadius;
  final double userBubbleMaxWidth;
  final double panelRadius;
  final double codeBlockRadius;
  final double threadMaxWidth;
  final double threadHorizontalPadding;
  final double threadTopPadding;
  final double threadBottomPadding;
  final double userMessageTopInset;
  final bool cotExpandReasoningOnOpen;
  final bool cotExpandToolsOnOpen;

  /// Auto-expand the latest message's chain-of-thought (see
  /// [AiMessageParts.chainOfThoughtAutoExpand]).
  final bool cotExpandLatestOnOpen;

  static AiMessageTheme of(BuildContext context) {
    return Theme.of(context).extension<AiMessageTheme>() ??
        AiMessageTheme.test();
  }

  Color resolveUserBubble(ColorScheme scheme) =>
      userBubbleColor ?? scheme.surfaceContainerHighest;

  Color resolveUserForeground(ColorScheme scheme) =>
      userBubbleForeground ?? scheme.onSurface;

  Color resolveMutedSurface(ColorScheme scheme) =>
      mutedSurface ?? scheme.surfaceContainerHighest.withValues(alpha: 0.55);

  Color resolveToolTrigger(ColorScheme scheme) =>
      toolTriggerColor ?? scheme.onSurfaceVariant;

  Color resolveToolSuccess(ColorScheme scheme) =>
      toolSuccessColor ??
      (scheme.brightness == Brightness.dark
          ? const Color(0xFF7BDCA5)
          : const Color(0xFF248A5A));

  Color resolveToolPanel(ColorScheme scheme) =>
      toolPanelColor ?? resolveMutedSurface(scheme);

  Color resolveReasoningBorder(ColorScheme scheme) =>
      reasoningBorderColor ?? scheme.outlineVariant.withValues(alpha: 0.7);

  @override
  AiMessageTheme copyWith({
    MarkdownTokens? markdown,
    Color? userBubbleColor,
    Color? userBubbleForeground,
    Color? mutedSurface,
    Color? toolTriggerColor,
    Color? toolSuccessColor,
    Color? toolPanelColor,
    Color? reasoningBorderColor,
    double? messageSpacing,
    double? partSpacing,
    double? userBubbleRadius,
    double? userBubbleMaxWidth,
    double? panelRadius,
    double? codeBlockRadius,
    double? threadMaxWidth,
    double? threadHorizontalPadding,
    double? threadTopPadding,
    double? threadBottomPadding,
    double? userMessageTopInset,
    bool? cotExpandReasoningOnOpen,
    bool? cotExpandToolsOnOpen,
    bool? cotExpandLatestOnOpen,
  }) {
    return AiMessageTheme(
      markdown: markdown ?? this.markdown,
      userBubbleColor: userBubbleColor ?? this.userBubbleColor,
      userBubbleForeground: userBubbleForeground ?? this.userBubbleForeground,
      mutedSurface: mutedSurface ?? this.mutedSurface,
      toolTriggerColor: toolTriggerColor ?? this.toolTriggerColor,
      toolSuccessColor: toolSuccessColor ?? this.toolSuccessColor,
      toolPanelColor: toolPanelColor ?? this.toolPanelColor,
      reasoningBorderColor: reasoningBorderColor ?? this.reasoningBorderColor,
      messageSpacing: messageSpacing ?? this.messageSpacing,
      partSpacing: partSpacing ?? this.partSpacing,
      userBubbleRadius: userBubbleRadius ?? this.userBubbleRadius,
      userBubbleMaxWidth: userBubbleMaxWidth ?? this.userBubbleMaxWidth,
      panelRadius: panelRadius ?? this.panelRadius,
      codeBlockRadius: codeBlockRadius ?? this.codeBlockRadius,
      threadMaxWidth: threadMaxWidth ?? this.threadMaxWidth,
      threadHorizontalPadding:
          threadHorizontalPadding ?? this.threadHorizontalPadding,
      threadTopPadding: threadTopPadding ?? this.threadTopPadding,
      threadBottomPadding: threadBottomPadding ?? this.threadBottomPadding,
      userMessageTopInset: userMessageTopInset ?? this.userMessageTopInset,
      cotExpandReasoningOnOpen:
          cotExpandReasoningOnOpen ?? this.cotExpandReasoningOnOpen,
      cotExpandToolsOnOpen: cotExpandToolsOnOpen ?? this.cotExpandToolsOnOpen,
      cotExpandLatestOnOpen:
          cotExpandLatestOnOpen ?? this.cotExpandLatestOnOpen,
    );
  }

  @override
  AiMessageTheme lerp(ThemeExtension<AiMessageTheme>? other, double t) {
    if (other is! AiMessageTheme) return this;
    return AiMessageTheme(
      markdown: t < 0.5 ? markdown : other.markdown,
      userBubbleColor: Color.lerp(userBubbleColor, other.userBubbleColor, t),
      userBubbleForeground: Color.lerp(
        userBubbleForeground,
        other.userBubbleForeground,
        t,
      ),
      mutedSurface: Color.lerp(mutedSurface, other.mutedSurface, t),
      toolTriggerColor: Color.lerp(toolTriggerColor, other.toolTriggerColor, t),
      toolSuccessColor: Color.lerp(toolSuccessColor, other.toolSuccessColor, t),
      toolPanelColor: Color.lerp(toolPanelColor, other.toolPanelColor, t),
      reasoningBorderColor: Color.lerp(
        reasoningBorderColor,
        other.reasoningBorderColor,
        t,
      ),
      messageSpacing:
          messageSpacing + (other.messageSpacing - messageSpacing) * t,
      partSpacing: partSpacing + (other.partSpacing - partSpacing) * t,
      userBubbleRadius:
          userBubbleRadius + (other.userBubbleRadius - userBubbleRadius) * t,
      userBubbleMaxWidth:
          userBubbleMaxWidth +
          (other.userBubbleMaxWidth - userBubbleMaxWidth) * t,
      panelRadius: panelRadius + (other.panelRadius - panelRadius) * t,
      codeBlockRadius:
          codeBlockRadius + (other.codeBlockRadius - codeBlockRadius) * t,
      threadMaxWidth:
          threadMaxWidth + (other.threadMaxWidth - threadMaxWidth) * t,
      threadHorizontalPadding:
          threadHorizontalPadding +
          (other.threadHorizontalPadding - threadHorizontalPadding) * t,
      threadTopPadding:
          threadTopPadding + (other.threadTopPadding - threadTopPadding) * t,
      threadBottomPadding:
          threadBottomPadding +
          (other.threadBottomPadding - threadBottomPadding) * t,
      userMessageTopInset:
          userMessageTopInset +
          (other.userMessageTopInset - userMessageTopInset) * t,
      cotExpandReasoningOnOpen: t < 0.5
          ? cotExpandReasoningOnOpen
          : other.cotExpandReasoningOnOpen,
      cotExpandToolsOnOpen: t < 0.5
          ? cotExpandToolsOnOpen
          : other.cotExpandToolsOnOpen,
      cotExpandLatestOnOpen: t < 0.5
          ? cotExpandLatestOnOpen
          : other.cotExpandLatestOnOpen,
    );
  }
}
