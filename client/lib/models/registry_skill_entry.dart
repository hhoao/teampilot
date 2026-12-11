import 'package:flutter/foundation.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

sealed class SkillInstallSpec {
  const SkillInstallSpec();
}

@immutable
final class GitDirSpec extends SkillInstallSpec {
  const GitDirSpec({
    required this.owner,
    required this.repo,
    this.branch = 'main',
    this.directory,
    this.readmeUrl,
  });

  final String owner;
  final String repo;
  final String branch;
  final String? directory;
  final String? readmeUrl;

  bool get isDirect => directory != null && directory!.trim().isNotEmpty;

  String get githubUrl => readmeUrl ?? 'https://github.com/$owner/$repo';

  @override
  bool operator ==(Object other) =>
      other is GitDirSpec &&
      owner == other.owner &&
      repo == other.repo &&
      branch == other.branch &&
      directory == other.directory &&
      readmeUrl == other.readmeUrl;

  @override
  int get hashCode => Object.hash(owner, repo, branch, directory, readmeUrl);
}

@immutable
final class PackageSpec extends SkillInstallSpec {
  const PackageSpec({
    required this.registryId,
    required this.slug,
    this.version,
  });

  final String registryId;
  final String slug;
  final String? version;

  String get entryKey => '$registryId:$slug';

  @override
  bool operator ==(Object other) =>
      other is PackageSpec &&
      registryId == other.registryId &&
      slug == other.slug &&
      version == other.version;

  @override
  int get hashCode => Object.hash(registryId, slug, version);
}

@immutable
class RegistrySkillEntry {
  const RegistrySkillEntry({
    required this.key,
    required this.name,
    required this.description,
    required this.sourceLabel,
    required this.install,
    this.detailUrl,
    this.metrics = const CatalogMetrics(),
  });

  final String key;
  final String name;
  final String description;
  final String sourceLabel;
  final String? detailUrl;
  final CatalogMetrics metrics;
  final SkillInstallSpec install;

  bool get isInstalledDirectly => switch (install) {
    PackageSpec() => true,
    GitDirSpec(:final isDirect) => isDirect,
  };

  String? get detailsUrl => switch (install) {
    GitDirSpec(:final githubUrl) => githubUrl,
    PackageSpec() => detailUrl,
  };
}
