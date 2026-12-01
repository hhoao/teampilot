import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n_extensions.dart';
import '../../../widgets/settings/workspace_section_navigation.dart';

/// Project-scoped workspace manage sections.
enum WorkspaceConfigSection implements WorkspaceSectionDescriptor {
  settings,
  skills,
  plugins,
  mcp,
  extensions,
  hooks;

  static const sections = values;

  @override
  String get routeSegment => switch (this) {
    WorkspaceConfigSection.settings => 'settings',
    WorkspaceConfigSection.skills => 'skills',
    WorkspaceConfigSection.plugins => 'plugins',
    WorkspaceConfigSection.mcp => 'mcp',
    WorkspaceConfigSection.extensions => 'extensions',
    WorkspaceConfigSection.hooks => 'hooks',
  };

  @override
  String routePath(String basePath) => '$basePath?section=$routeSegment';

  @override
  String title(AppLocalizations l10n) => switch (this) {
    WorkspaceConfigSection.settings => l10n.homeWorkspace.workspaceSettings,
    WorkspaceConfigSection.skills => l10n.homeWorkspace.workspaceSkills,
    WorkspaceConfigSection.plugins => l10n.homeWorkspace.workspacePlugins,
    WorkspaceConfigSection.mcp => l10n.homeWorkspace.workspaceMcp,
    WorkspaceConfigSection.extensions => l10n.homeWorkspace.workspaceExtensions,
    WorkspaceConfigSection.hooks => l10n.homeWorkspace.workspaceHooks,
  };

  @override
  IconData get icon => workspaceConfigSectionIcon(this);

  static WorkspaceConfigSection? fromSegment(String? segment) {
    final value = segment?.trim();
    if (value == null || value.isEmpty) return null;
    for (final section in values) {
      if (section.routeSegment == value) return section;
    }
    return null;
  }
}

IconData workspaceConfigSectionIcon(WorkspaceConfigSection section) =>
    switch (section) {
      WorkspaceConfigSection.settings => Icons.tune_outlined,
      WorkspaceConfigSection.skills => Icons.extension_outlined,
      WorkspaceConfigSection.plugins => Icons.widgets_outlined,
      WorkspaceConfigSection.mcp => Icons.hub_outlined,
      WorkspaceConfigSection.extensions => Icons.power_outlined,
      WorkspaceConfigSection.hooks => Icons.bolt_outlined,
    };
