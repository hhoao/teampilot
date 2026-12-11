class SkillPackageInstallPlan {
  const SkillPackageInstallPlan({
    required this.version,
    required this.downloadUrl,
    this.sha256,
  });

  final String version;
  final String downloadUrl;
  final String? sha256;
}

abstract interface class SkillPackageResolver {
  Future<SkillPackageInstallPlan> resolvePackage(String slug);
}

typedef SkillPackageResolverLookup =
    Future<SkillPackageResolver?> Function(String registryId);
