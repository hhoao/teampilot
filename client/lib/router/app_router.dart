import 'dart:io';

import 'package:teampilot/models/agent_identity.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_ui/shared_ui.dart';

import '../cubits/chat_cubit.dart';
import '../cubits/config_cubit.dart';
import '../pages/config/config_workspace.dart';
import '../pages/home_workspace/home_workspace_shell.dart';
import '../pages/llm_config/llm_config_workspace.dart';
import '../pages/extensions/extension_management_page.dart';
import '../pages/skills/skill_management_page.dart';
import '../pages/plugins/plugin_management_page.dart';
import '../pages/mcp/mcp_management_page.dart';
import '../pages/hooks/hook_management_page.dart';
import '../pages/onboarding/onboarding_gate.dart';
import '../pages/startup_gate.dart';
import '../pages/team_config/team_config_page.dart';
import '../widgets/android_work_environment_selector.dart';
import 'android_shell_chrome.dart';
import 'settings_chrome_home_sidebar.dart';
import '../models/layout_preferences.dart';
import '../services/workspace/workspace_pane_policy.dart';
import '../widgets/desktop_window_title_bar.dart';
import '../widgets/splash_deferred_shell.dart';

final _workspaceEntryNotifier = ValueNotifier<String>('/home-v2');

@visibleForTesting
String workspaceEntryLocationFor({
  required WorkspaceEntryMode mode,
  String? lastOpenedWorkspaceId,
}) {
  if (mode != WorkspaceEntryMode.lastWorkspace) {
    return '/home-v2';
  }
  final workspaceId = lastOpenedWorkspaceId?.trim() ?? '';
  if (workspaceId.isEmpty) {
    return '/home-v2';
  }
  return '/home-v2/workspace/$workspaceId';
}

/// Apply the user's startup view preference. Call after [LayoutCubit.load()]
/// during bootstrap, before the first route is resolved.
void applyWorkspaceEntryMode(
  WorkspaceEntryMode mode, {
  String? lastOpenedWorkspaceId,
}) {
  _workspaceEntryNotifier.value = workspaceEntryLocationFor(
    mode: mode,
    lastOpenedWorkspaceId: lastOpenedWorkspaceId,
  );
}

/// Re-apply [lastWorkspace] after workspace index loads so missing ids fall back.
@visibleForTesting
String? libraryRootRedirect(String path) {
  return switch (path) {
    '/skills' => '/skills/installed',
    '/plugins' => '/plugins/installed',
    '/mcp' => '/mcp/installed',
    '/extensions' => '/extensions/installed',
    _ => null,
  };
}

void reapplyWorkspaceEntryFromPreferences(
  LayoutPreferences preferences, {
  Set<String>? knownWorkspaceIds,
}) {
  if (preferences.workspaceEntryMode != WorkspaceEntryMode.lastWorkspace) {
    return;
  }
  final workspaceId = preferences.lastOpenedWorkspaceId.trim();
  if (workspaceId.isEmpty) {
    applyWorkspaceEntryMode(WorkspaceEntryMode.home);
    return;
  }
  if (knownWorkspaceIds != null && !knownWorkspaceIds.contains(workspaceId)) {
    applyWorkspaceEntryMode(WorkspaceEntryMode.home);
    return;
  }
  applyWorkspaceEntryMode(
    WorkspaceEntryMode.lastWorkspace,
    lastOpenedWorkspaceId: workspaceId,
  );
}

/// Guard for `/home-v2/workspace/:workspaceId`.
///
/// Workspace ids are scoped to the home plane. The device-local
/// `lastOpenedWorkspaceId` (and a pending home switch) can point at a workspace
/// from another home; rendering that route paints an empty body because
/// [HomeWorkspaceBodyStack] has no matching workspace for the tab.
///
/// The index is authoritative: an empty list means the current home's index has
/// not loaded yet (or the home has no workspaces), so the restore decision
/// stays with [reapplyWorkspaceEntryFromPreferences], which re-applies the
/// notifier once the index lands.
@visibleForTesting
String? homeWorkspaceRouteRedirect({
  required String? workspaceId,
  required Iterable<String> workspaceIds,
}) {
  if (workspaceId == null || workspaceId.trim().isEmpty) return '/home-v2';
  for (final id in workspaceIds) {
    if (id == workspaceId) return null;
  }
  return '/home-v2';
}

final appRouter = GoRouter(
  refreshListenable: _workspaceEntryNotifier,
  initialLocation: _workspaceEntryNotifier.value,
  routes: [
    // App-wide gates run once above both workspace shells so first-run setup
    // and SSH startup checks apply regardless of entry mode.
    ShellRoute(
      builder: (context, state, child) => OnboardingGate(
        key: onboardingGateKey,
        child: StartupGate(child: child),
      ),
      routes: [
        // Apifox-style workspace home — title bar + open workspace tabs live in
        // [HomeShell]; [HomeWorkspaceBodyStack] owns the visible body.
        ShellRoute(
          builder: (context, state, child) => SplashDeferredShell(
            child: HomeShell(location: state.uri.toString()),
          ),
          routes: [
            GoRoute(
              path: '/home-v2',
              pageBuilder: (context, state) =>
                  const NoTransitionPage(child: SizedBox.shrink()),
            ),
            GoRoute(
              path: '/home-v2/workspace/:workspaceId/manage',
              redirect: (context, state) {
                final id = state.pathParameters['workspaceId'];
                if (id == null) return '/home-v2';
                final section = state.uri.queryParameters['section'];
                final profile = state.uri.queryParameters['profile'];
                final params = <String, String>{'view': 'manage'};
                if (section != null && section.isNotEmpty) {
                  params['section'] = section;
                }
                if (profile != null && profile.isNotEmpty) {
                  params['profile'] = profile;
                }
                return Uri(
                  path: '/home-v2/workspace/$id',
                  queryParameters: params,
                ).toString();
              },
            ),
            GoRoute(
              path: '/home-v2/workspace/:workspaceId',
              redirect: (context, state) {
                final workspaces = context.read<ChatCubit>().state.workspaces;
                // Empty: the current home's index is still loading. The
                // workspace-entry reapply runs after it lands and refreshes the
                // router, which re-runs this redirect with the real index.
                if (workspaces.isEmpty) return null;
                return homeWorkspaceRouteRedirect(
                  workspaceId: state.pathParameters['workspaceId'],
                  workspaceIds: [
                    for (final workspace in workspaces) workspace.workspaceId,
                  ],
                );
              },
              pageBuilder: (context, state) =>
                  const NoTransitionPage(child: SizedBox.shrink()),
            ),
          ],
        ),
        ShellRoute(
          builder: _settingsChromeShell,
          routes: [
            GoRoute(
              path: '/config',
              redirect: (context, state) {
                if (Platform.isAndroid) return null;
                return '/config/layout';
              },
              pageBuilder: (context, state) =>
                  const NoTransitionPage(child: ConfigSettingsHubPage()),
            ),
            GoRoute(
              path: '/config/layout',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: ConfigWorkspace(section: ConfigSection.layout),
              ),
            ),
            GoRoute(
              path: '/config/llm/:cli/provider/:providerName/models',
              redirect: (context, state) =>
                  '/providers/${state.pathParameters['cli']}/provider/${state.pathParameters['providerName']}/models',
            ),
            GoRoute(
              path: '/config/llm/:cli/provider/:providerName/edit',
              redirect: (context, state) =>
                  '/providers/${state.pathParameters['cli']}/provider/${state.pathParameters['providerName']}/edit',
            ),
            GoRoute(
              path: '/config/llm/:cli/provider/:providerName',
              redirect: (context, state) =>
                  '/providers/${state.pathParameters['cli']}/provider/${state.pathParameters['providerName']}',
            ),
            GoRoute(
              path: '/config/llm/:cli/provider/add',
              redirect: (context, state) =>
                  '/providers/${state.pathParameters['cli']}/provider/add',
            ),
            GoRoute(
              path: '/config/llm/:cli',
              redirect: (context, state) =>
                  '/providers/${state.pathParameters['cli']}',
            ),
            GoRoute(
              path: '/config/llm',
              redirect: (context, state) => '/providers/claude',
            ),
            GoRoute(
              path: '/providers',
              redirect: (context, state) {
                if (Platform.isAndroid) return null;
                return '/providers/claude';
              },
              pageBuilder: (context, state) =>
                  const NoTransitionPage(child: LlmConfigWorkspace()),
            ),
            GoRoute(
              path: '/providers/:cli',
              pageBuilder: (context, state) => NoTransitionPage(
                child: LlmConfigWorkspace(
                  initialCli: _appProviderCliFromRoute(state),
                ),
              ),
            ),
            GoRoute(
              path: '/providers/:cli/provider/add',
              pageBuilder: (context, state) => NoTransitionPage(
                child: Platform.isAndroid
                    ? LlmProviderAddPage(cli: _appProviderCliFromRoute(state))
                    : LlmConfigWorkspace(
                        initialCli: _appProviderCliFromRoute(state),
                        showAddProviderOnOpen: true,
                      ),
              ),
            ),
            GoRoute(
              path: '/providers/:cli/provider/:providerName',
              pageBuilder: (context, state) => NoTransitionPage(
                child: LlmProviderConfigPage(
                  cli: _appProviderCliFromRoute(state),
                  providerName: Uri.decodeComponent(
                    state.pathParameters['providerName']!,
                  ),
                ),
              ),
            ),
            GoRoute(
              path: '/providers/:cli/provider/:providerName/edit',
              pageBuilder: (context, state) => NoTransitionPage(
                child: LlmProviderEditPage(
                  cli: _appProviderCliFromRoute(state),
                  providerName: Uri.decodeComponent(
                    state.pathParameters['providerName']!,
                  ),
                ),
              ),
            ),
            GoRoute(
              path: '/providers/:cli/provider/:providerName/models',
              pageBuilder: (context, state) => NoTransitionPage(
                child: LlmProviderModelsPage(
                  cli: _appProviderCliFromRoute(state),
                  providerName: Uri.decodeComponent(
                    state.pathParameters['providerName']!,
                  ),
                ),
              ),
            ),
            GoRoute(
              path: '/config/session',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: ConfigWorkspace(section: ConfigSection.session),
              ),
            ),
            GoRoute(
              path: '/config/cli',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: ConfigWorkspace(section: ConfigSection.cli),
              ),
            ),
            GoRoute(
              path: '/config/ai-features',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: ConfigWorkspace(section: ConfigSection.aiFeatures),
              ),
            ),
            GoRoute(
              path: '/config/remote-connections',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: ConfigWorkspace(
                  section: ConfigSection.remoteConnections,
                ),
              ),
            ),
            GoRoute(
              path: '/config/ssh-profiles',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: ConfigWorkspace(section: ConfigSection.sshProfiles),
              ),
            ),
            GoRoute(
              path: '/config/vault',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: ConfigWorkspace(section: ConfigSection.vault),
              ),
            ),
            GoRoute(
              path: '/config/connect',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: ConfigWorkspace(section: ConfigSection.connect),
              ),
            ),
            GoRoute(
              path: '/config/github',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: ConfigWorkspace(section: ConfigSection.github),
              ),
            ),
            GoRoute(
              path: '/config/download-sources',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: ConfigWorkspace(section: ConfigSection.downloadSources),
              ),
            ),
            GoRoute(
              path: '/config/discovery',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: ConfigWorkspace(section: ConfigSection.discovery),
              ),
            ),
            GoRoute(
              path: '/config/shortcuts',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: ConfigWorkspace(section: ConfigSection.shortcuts),
              ),
            ),
            GoRoute(
              path: '/config/about',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: ConfigWorkspace(section: ConfigSection.about),
              ),
            ),
            GoRoute(
              path: '/config/logs',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: ConfigWorkspace(section: ConfigSection.logs),
              ),
            ),
            GoRoute(
              path: '/config/storage',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: ConfigWorkspace(section: ConfigSection.storage),
              ),
            ),
            GoRoute(
              path: '/team-config',
              redirect: (context, state) {
                if (Platform.isAndroid) return null;
                return '/team-config/team';
              },
              pageBuilder: (context, state) =>
                  const NoTransitionPage(child: TeamConfigHubPage()),
            ),
            GoRoute(
              path: '/team-config/team',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: TeamConfigPage(section: TeamConfigSection.team),
              ),
            ),
            GoRoute(
              path: '/team-config/skills',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: TeamConfigPage(section: TeamConfigSection.skills),
              ),
            ),
            GoRoute(
              path: '/team-config/plugins',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: TeamConfigPage(section: TeamConfigSection.plugins),
              ),
            ),
            GoRoute(
              path: '/team-config/mcp',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: TeamConfigPage(section: TeamConfigSection.mcp),
              ),
            ),
            GoRoute(
              path: '/team-config/extensions',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: TeamConfigPage(section: TeamConfigSection.extensions),
              ),
            ),
            GoRoute(
              path: '/team-config/members/:memberId',
              pageBuilder: (context, state) => NoTransitionPage(
                child: TeamConfigPage(
                  section: TeamConfigSection.members,
                  memberId: state.pathParameters['memberId'],
                ),
              ),
            ),
            GoRoute(
              path: '/skills',
              redirect: (context, state) => libraryRootRedirect(state.uri.path),
            ),
            GoRoute(
              path: '/skills/installed',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: SkillManagementPage(section: SkillSection.installed),
              ),
            ),
            GoRoute(
              path: '/skills/discovery',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: SkillManagementPage(section: SkillSection.discovery),
              ),
            ),
            GoRoute(
              path: '/skills/registries',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: SkillManagementPage(section: SkillSection.registries),
              ),
            ),
            GoRoute(
              path: '/extensions',
              redirect: (context, state) => libraryRootRedirect(state.uri.path),
            ),
            GoRoute(
              path: '/extensions/installed',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: ExtensionManagementPage(
                  section: ExtensionSection.installed,
                ),
              ),
            ),
            GoRoute(
              path: '/plugins',
              redirect: (context, state) => libraryRootRedirect(state.uri.path),
            ),
            GoRoute(
              path: '/plugins/installed',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: PluginManagementPage(section: PluginSection.installed),
              ),
            ),
            GoRoute(
              path: '/plugins/discovery',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: PluginManagementPage(section: PluginSection.discovery),
              ),
            ),
            GoRoute(
              path: '/plugins/marketplaces',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: PluginManagementPage(
                  section: PluginSection.marketplaces,
                ),
              ),
            ),
            GoRoute(
              path: '/mcp',
              redirect: (context, state) => libraryRootRedirect(state.uri.path),
            ),
            GoRoute(
              path: '/mcp/installed',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: McpManagementPage(section: McpSection.installed),
              ),
            ),
            GoRoute(
              path: '/mcp/discovery',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: McpManagementPage(section: McpSection.discovery),
              ),
            ),
            GoRoute(
              path: '/mcp/registries',
              pageBuilder: (context, state) => const NoTransitionPage(
                child: McpManagementPage(section: McpSection.registries),
              ),
            ),
            GoRoute(
              path: '/hooks',
              pageBuilder: (context, state) =>
                  const NoTransitionPage(child: HookManagementPage()),
            ),
            GoRoute(
              path: '/ssh-profiles',
              redirect: (context, state) => '/config/ssh-profiles',
            ),
          ],
        ),
      ],
    ),
  ],
);

Widget _settingsChromeShell(
  BuildContext context,
  GoRouterState state,
  Widget child,
) {
  final path = state.uri.path;
  final width = MediaQuery.sizeOf(context).width;
  final useMobileDrawer =
      Platform.isAndroid || width < WorkspacePanePolicy.narrowBreakpointWidth;

  if (useMobileDrawer) {
    final hideDrawer = AndroidShellChrome.shouldHideDrawer(path);
    return TpSidebarProvider(
      mobileBreakpoint: WorkspacePanePolicy.narrowBreakpointWidth,
      edgeOpenEnabled: !hideDrawer,
      child: Scaffold(
        appBar: AppBar(
          title: Text(AndroidShellChrome.title(context, path)),
          leadingWidth: hideDrawer
              ? TpIconButton.chromeAlignedSize(context) +
                    TpMobileChrome.leadingInset
              : null,
          leading: hideDrawer
              ? TpMobileLeading(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TpIconButton(
                      icon: Icons.arrow_back,
                      size: TpIconButton.chromeAlignedSize(context),
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).backButtonTooltip,
                      onTap: () => AndroidShellChrome.pop(context, path),
                    ),
                  ),
                )
              : const TpSidebarTrigger(),
          actions: const [AndroidWorkEnvironmentSelector()],
        ),
        body: Row(
          children: [
            TpSidebar(
              collapsible: TpSidebarCollapsible.offcanvas,
              child: SettingsChromeHomeSidebar(path: path),
            ),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }

  return Scaffold(
    body: DesktopWindowChrome(child: SafeArea(top: false, child: child)),
  );
}

AgentId _appProviderCliFromRoute(GoRouterState state) {
  return decodeAgentId(
    state.pathParameters['cli'],
    fallback: kDefaultAgentId.value,
  );
}
