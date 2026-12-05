import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../agent_capability.dart';
import '../agent_ports.dart';

export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show ResourceRepresentation;

/// How a resource kind is represented inside a CLI's CONFIG_DIR.
///
/// SkillHub contract: how skills land in a CLI's CONFIG_DIR and how they are
/// invoked in prompt text. Contains NO provisioning logic — the plan builder
/// describes the target shape; the host applies the plan.
abstract interface class SkillCapability implements AgentCapability {
  /// Subdirectory (relative to the CONFIG_DIR) where skill entries live
  /// (e.g. 'skills', 'skill', 'skills-cursor').
  String get skillsSubdir;

  /// How skills are represented inside the CLI's CONFIG_DIR.
  ResourceRepresentation get skillsRepresentation;

  /// The character that prefixes a skill invocation (`/` for Claude, `$` for
  /// Codex). Also opens the compose skill menu alongside `/`.
  String get skillInvocationPrefix;

  /// Renders the prompt text that invokes [skillName]. [namespace] is the
  /// plugin name when the skill ships inside a plugin bundle.
  String skillInvocationText(String skillName, {String? namespace});

  /// Plans materialization of already-assembled neutral skill artifacts into
  /// this CLI's target directory. Catalog and scope resolution do not belong
  /// here; the host applies [SkillMaterializePlan.plan].
  Future<SkillMaterializePlan> planSkills({
    required AgentWritableFileSystem fs,
    required String configDir,
    required Iterable<SkillContribution> contributions,
  });
}

/// A planned skills materialization plus soft diagnostics.
///
/// [errors] describe sources that are missing or could not be planned; the
/// host surfaces them as launch warnings rather than failing the launch.
final class SkillMaterializePlan {
  const SkillMaterializePlan({
    required this.plan,
    this.linked = const [],
    this.errors = const [],
  });

  final ApplyPlan plan;
  final List<String> linked;
  final List<String> errors;
}

/// Shared target-side implementation for linked-directory skill CLIs.
///
/// The capability owns only target naming and directory layout. Providers and
/// assemblers have already selected the contributions before this is called.
mixin SkillCapabilityMaterializationMixin {
  String get skillsSubdir;

  /// Plugin-bundled skills already load from the plugin tree as
  /// `/plugin:skill` (Claude-family). Linking them again into [skillsSubdir]
  /// under a filesystem-safe `--` name makes Claude Code treat them as unknown
  /// user skills (`/plugin--skill`).
  bool get linksPluginSkills => true;

  Future<SkillMaterializePlan> planSkills({
    required AgentWritableFileSystem fs,
    required String configDir,
    required Iterable<SkillContribution> contributions,
  }) async {
    final path = fs.pathContext;
    final kindDir = path.join(configDir, skillsSubdir);
    final builder = AgentConfigPlanBuilder(
      fs: fs,
      workRoot: configDir,
      operationPrefix: 'skills',
    );

    final ordered = List<SkillContribution>.of(contributions);
    final usedNames = <String>{};
    final desired = <({String id, String linkName, String sourceDir})>[];
    for (final contribution in ordered) {
      final artifact = contribution.artifact;
      if (artifact is! SkillDirectoryArtifact) continue;
      if (!linksPluginSkills &&
          contribution.origin.kind == ResourceOriginKind.plugin) {
        continue;
      }

      var linkName = targetSafeSkillLinkName(
        contribution.invocationName,
        namespace: contribution.namespace,
      );
      if (!usedNames.add(linkName)) {
        var suffix = 2;
        final base = linkName;
        while (!usedNames.add(linkName)) {
          linkName = '$base--$suffix';
          suffix++;
        }
      }
      desired.add((
        id: contribution.id,
        linkName: linkName,
        sourceDir: artifact.sourceDirectory,
      ));
    }

    final existing = await _listNames(fs, kindDir);
    final desiredNames = {for (final ref in desired) ref.linkName};
    for (final name in existing) {
      if (!desiredNames.contains(name)) {
        builder.removePath(path.join(kindDir, name));
      }
    }

    final linked = <String>[];
    final errors = <String>[];
    for (final ref in desired) {
      final target = path.join(kindDir, ref.linkName);
      final src = await fs.stat(ref.sourceDir);
      if (!src.isDirectory) {
        errors.add('${ref.id}: source missing at ${ref.sourceDir}');
        continue;
      }
      if (existing.contains(ref.linkName)) {
        // Present already. Keep a symlink that points at the right source;
        // otherwise rebuild (stale target, or a prior copy that may be stale).
        final current = await fs.readSymlinkTarget(target);
        if (current == ref.sourceDir) {
          linked.add(ref.linkName);
          continue;
        }
        builder.removePath(target);
      }
      builder.materializeDirectory(target, source: ref.sourceDir);
      linked.add(ref.linkName);
    }

    return SkillMaterializePlan(
      plan: builder.build(),
      linked: linked,
      errors: errors,
    );
  }

  Future<Set<String>> _listNames(
    AgentWritableFileSystem fs,
    String kindDir,
  ) async {
    try {
      final entries = await fs.listDir(kindDir);
      return {for (final entry in entries) entry.name};
    } on Object {
      return const {};
    }
  }
}

/// Claude-style `/skill-name` and namespaced `/plugin:skill`.
///
/// [leadingSeparator] is prepended before the prefix when a CLI only
/// recognizes a slash command after whitespace (opencode) — inserting
/// ` /skill-name` keeps the `/` from gluing to the preceding text.
///
/// Namespace uses `:`, matching Claude Code plugin skills. `--` is only for
/// filesystem link names via [targetSafeSkillLinkName], never invocation.
class DefaultSkillInvocationSyntaxCapability {
  const DefaultSkillInvocationSyntaxCapability({this.leadingSeparator = ''});

  final String leadingSeparator;

  String get skillInvocationPrefix => '/';

  String skillInvocationText(String skillName, {String? namespace}) {
    final safeSkillName = targetSafeSkillLinkName(skillName);
    final trimmedNamespace = namespace?.trim();
    if (trimmedNamespace == null || trimmedNamespace.isEmpty) {
      return '$leadingSeparator/$safeSkillName';
    }
    final safeNamespace = targetSafeSkillLinkName(trimmedNamespace);
    return '$leadingSeparator/$safeNamespace:$safeSkillName';
  }
}
