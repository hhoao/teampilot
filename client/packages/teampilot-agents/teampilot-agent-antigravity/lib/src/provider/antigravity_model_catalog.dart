/// Helpers for the live `agy models` list: [parseModels] reads its output
/// (first column of each non-empty line) and [collapse] normalizes ids.
///
/// The ACP adapter's `model` config ids are collapsed: thinking effort is a
/// separate option (`thinking_level`), so the catalog strips the CLI's
/// `-high` / `-medium` / `-low` suffixes. Until that option is wired, the
/// effort pickers stay hidden.
abstract final class AntigravityModelCatalog {
  const AntigravityModelCatalog._();

  /// Strips a trailing CLI effort suffix so a saved/seeded slug maps to the
  /// adapter's collapsed model id.
  static String collapse(String modelId) => modelId.trim().replaceFirst(
    RegExp(r'-(?:high|medium|low)$', caseSensitive: false),
    '',
  );

  static List<String> parseModels(String stdout) => [
    for (final line in stdout.split('\n'))
      if (line.trim().isNotEmpty) line.trim().split(RegExp(r'\s+')).first,
  ];
}
