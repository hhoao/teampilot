abstract final class TuiAutomationNeedle {
  TuiAutomationNeedle._();

  static const busTag = '[teammate-bus]';
  static const maxNeedleChars = 40;
  static final collapsedPastePattern = RegExp(r'\[Pasted [^\]]+\]');

  static String forText(String text) {
    final trimmed = text.trim();
    final flat = trimmed.replaceAll(RegExp(r'[\r\n]+'), ' ');
    if (flat.startsWith(busTag)) {
      return flat.length <= maxNeedleChars
          ? flat
          : flat.substring(0, maxNeedleChars);
    }
    if (flat.length <= maxNeedleChars) return flat;
    return flat.substring(flat.length - maxNeedleChars);
  }

  static String? collapsedPasteNeedle(String haystack) =>
      collapsedPastePattern.firstMatch(haystack)?.group(0);
}
