import 'registry_skill_entry.dart';

class UnifiedSkillEntry {
  const UnifiedSkillEntry({
    required this.skill,
    required this.sourceId,
    this.repoKey,
  });

  final RegistrySkillEntry skill;
  final String sourceId;

  /// git 源过滤用（`owner__name`）。
  final String? repoKey;

  String get dedupeKey => skill.key.toLowerCase();
}
