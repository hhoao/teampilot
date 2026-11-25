/// Portable pre-boot executable facts.
final class ExecutablePolicy {
  const ExecutablePolicy({
    required this.defaultExecutableName,
    required this.preferencesPathKey,
    required this.labelKey,
  });

  final String defaultExecutableName;
  final String preferencesPathKey;
  final String labelKey;
}
