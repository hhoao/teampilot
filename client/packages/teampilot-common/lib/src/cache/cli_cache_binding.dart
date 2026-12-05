final class CliCacheBinding {
  const CliCacheBinding({
    required this.cacheRel,
    required this.toolRel,
    this.isFile = false,
  });

  final String cacheRel;
  final String toolRel;
  final bool isFile;
}
