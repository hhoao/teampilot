/// Splits an agent's model description into display tags and the account
/// credit multiplier.
///
/// Agents quote the multiplier in several shapes: `x0.29 credits`, bare
/// `x0.00`, `0.3×`, or as the last tag of a summary such as
/// `Reasoning · Vision · New · 0.50x Credit`. Structured metadata wins before
/// this is consulted; it only covers text-only agents.
({String? description, String? creditMultiplier}) splitModelCreditText(
  String? text,
) {
  final value = text?.trim();
  if (value == null || value.isEmpty) {
    return (description: null, creditMultiplier: null);
  }
  const separator = '·';
  final parts = value.split(separator);
  final last = parts.last.trim();
  if (!isCreditMultiplierText(last)) {
    return (description: value, creditMultiplier: null);
  }
  final tags = parts
      .take(parts.length - 1)
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .join(' $separator ');
  return (description: tags.isEmpty ? null : tags, creditMultiplier: last);
}

/// True when [text] is only a credit multiplier token.
///
/// Accepts an optional leading or trailing `x` / `×`, an optional
/// `credit`/`credits` word, and any decimal number. A word that merely ends in
/// `x` (`box`) is not a multiplier.
bool isCreditMultiplierText(String text) {
  var value = text.trim().toLowerCase();
  if (value.isEmpty) return false;
  if (value.endsWith('credits')) {
    value = value.substring(0, value.length - 'credits'.length).trimRight();
  } else if (value.endsWith('credit')) {
    value = value.substring(0, value.length - 'credit'.length).trimRight();
  }
  if (value.isEmpty) return false;
  if (value.endsWith('x') || value.endsWith('×')) {
    final head = value.substring(0, value.length - 1).trimRight();
    if (double.tryParse(head) != null) return true;
    if (head.isEmpty) return false;
  }
  if (value.startsWith('x') || value.startsWith('×')) {
    value = value.substring(1).trimLeft();
  }
  return double.tryParse(value) != null;
}
