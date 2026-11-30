/// CodeBuddy-style credit multiplier (`x0.29 credits`) an agent may report as
/// a model description.
final _creditMultiplierPattern = RegExp(
  r'^x?\s*\d+(?:\.\d+)?\s*credits?$',
  caseSensitive: false,
);

/// Splits an agent model description into its inline text and its credit
/// multiplier.
///
/// A pure multiplier never wraps to a second line or crowds the inline suffix:
/// it becomes the row's trailing label instead.
({String? description, String? creditLabel}) splitModelCreditDescription(
  String? description,
) {
  final text = description?.trim();
  if (text == null || text.isEmpty) {
    return (description: null, creditLabel: null);
  }
  if (_creditMultiplierPattern.hasMatch(text)) {
    return (description: null, creditLabel: text);
  }
  return (description: text, creditLabel: null);
}
