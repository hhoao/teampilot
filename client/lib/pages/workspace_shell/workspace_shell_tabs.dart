import 'package:teampilot_common/agent_id.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:shared_ui/shared_ui.dart';
import '../../models/git_compare.dart';

import '../../cubits/agent_attention_cubit.dart';
import '../../cubits/chat_cubit.dart';
import '../../cubits/seat_lease_cubit.dart';
import '../../cubits/layout_cubit.dart';
import '../../cubits/shortcut_cubit.dart';
import '../../cubits/workbench/workbench_cubit.dart';
import '../../cubits/workbench/workbench_tab.dart';
import '../../l10n/l10n_extensions.dart';
import '../../services/cli/registry/cli_tool_registry_scope.dart';
import '../../services/commands/command_ids.dart';
import '../../services/commands/command_tooltip.dart';
import '../../services/commands/key_chord.dart';
import '../../services/io/file_path_actions.dart';
import '../../services/storage/runtime_context.dart';
import '../../services/workbench/tab_menu/default_workbench_tab_menu_sources.dart';
import '../../services/workbench/tab_menu/workbench_tab_menu_composer.dart';
import '../../services/workbench/tab_menu/workbench_tab_menu_context.dart';
import '../../services/workbench/tab_menu/workbench_tab_menu_source.dart';
import '../../services/workspace/workspace_tools_scope.dart';
import '../../theme/workspace_surface_layers.dart';
import '../../utils/session/session_row_content.dart';
import '../../utils/ui/app_keys.dart';
import '../../widgets/cli/cli_brand_icon.dart';
import '../../widgets/session_working_spinner.dart';
import '../../widgets/workbench/workbench_tab_drag.dart';
import 'workspace_shell_models.dart';

/// Reconstructs the [WorkbenchTabId] a projected [TabInfo] stands for, or null
/// for kinds without a direct id mapping (floating surfaces). Used by tab-strip
/// drag wiring, which needs the strip-level tab identity from the projection.
WorkbenchTabId? workbenchTabIdFromTabInfo(TabInfo tab) {
  final kind = tab.kind;
  if (kind == null) return null;
  return switch (kind) {
    WorkbenchTabKind.session => WorkbenchTabId.session(tab.id),
    WorkbenchTabKind.file => WorkbenchTabId.file(tab.id),
    WorkbenchTabKind.diff => () {
      final identity = WorkbenchTabId.parseDiffStorageKey(tab.id);
      return identity == null ? null : WorkbenchTabId.diff(identity);
    }(),
    WorkbenchTabKind.shell => WorkbenchTabId.shell(tab.id),
    WorkbenchTabKind.run => WorkbenchTabId.run(tab.id),
    WorkbenchTabKind.htmlPreview => WorkbenchTabId.htmlPreview(tab.id),
    WorkbenchTabKind.gitGraph => WorkbenchTabId.gitGraph(tab.id),
    WorkbenchTabKind.gitCompare => () {
      final spec = GitCompareSpec.tryParseTabId(tab.id);
      return spec == null ? null : WorkbenchTabId.gitCompare(spec);
    }(),
  };
}

/// Per-strip drag wiring for [WorkspaceShellTabRow]: when set, every tab chip
/// becomes a [WorkbenchTabDraggable] drag source owned by [sourceGroupId].
/// [onDrop] receives the dragged tab, the drop region's group id, and the
/// computed zone — hosts wire it to [dispatchSplitDrop].
class WorkspaceShellTabDrag {
  const WorkspaceShellTabDrag({
    required this.sourceGroupId,
    required this.onDrop,
  });

  final String sourceGroupId;
  final void Function(
    WorkbenchTabId tab,
    String targetGroupId,
    SplitDropZone zone,
  )
  onDrop;
}

/// Sidebar + right-tools visibility toggles for the workspace IDE shell.
class WorkspaceShellPaneVisibilityToggles extends StatelessWidget {
  const WorkspaceShellPaneVisibilityToggles({
    required this.workspaceId,
    super.key,
  });

  final String workspaceId;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const WorkspaceShellSidebarVisibilityToggle(),
        const SizedBox(width: 2),
        WorkspaceShellRightToolsVisibilityToggle(workspaceId: workspaceId),
      ],
    );
  }
}

class WorkspaceShellRightToolsVisibilityToggle extends StatelessWidget {
  const WorkspaceShellRightToolsVisibilityToggle({
    required this.workspaceId,
    super.key,
  });

  final String workspaceId;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    context.select<ShortcutCubit, Map<String, List<KeyChord>>>(
      (c) => c.state.overrides,
    );
    final composeLanding = context.select<WorkbenchCubit, bool>(
      (w) => w.centerLandingActive(workspaceId),
    );
    return BlocBuilder<LayoutCubit, LayoutState>(
      buildWhen: (a, b) =>
          a.preferences.rightToolsVisible != b.preferences.rightToolsVisible ||
          a.landingRightToolsOverride != b.landingRightToolsOverride,
      builder: (context, state) {
        final visible = composeLanding
            ? (state.landingRightToolsOverride ?? false)
            : state.preferences.rightToolsVisible;
        return TpIconButton(
          key: AppKeys.rightToolsVisibilityButton,
          iconWidget: SvgPicture.asset(
            'assets/icons/panel_right.svg',
            width: context.tpIconSizes.md,
            height: context.tpIconSizes.md,
            theme: SvgTheme(
              currentColor: visible ? cs.primary : cs.onSurfaceVariant,
            ),
          ),
          tooltip: commandTooltip(
            context,
            visible ? l10n.rightToolsPanelHidden : l10n.rightToolsPanelVisible,
            CommandIds.toggleSecondarySidebar,
          ),
          color: visible ? cs.primary : cs.onSurfaceVariant,
          backgroundColor: Colors.transparent,
          onTap: () => context.read<LayoutCubit>().toggleRightTools(
            composeLanding: composeLanding,
          ),
        );
      },
    );
  }
}

class WorkspaceShellSidebarVisibilityToggle extends StatelessWidget {
  const WorkspaceShellSidebarVisibilityToggle({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    context.select<ShortcutCubit, Map<String, List<KeyChord>>>(
      (c) => c.state.overrides,
    );
    return BlocBuilder<LayoutCubit, LayoutState>(
      buildWhen: (a, b) =>
          a.preferences.sidebarVisible != b.preferences.sidebarVisible ||
          a.narrowLeftSuppressed != b.narrowLeftSuppressed,
      builder: (context, state) {
        final effectiveOpen =
            state.preferences.sidebarVisible && !state.narrowLeftSuppressed;
        return TpIconButton(
          key: AppKeys.sidebarVisibilityButton,
          iconWidget: SvgPicture.asset(
            'assets/icons/panel_left.svg',
            width: context.tpIconSizes.md,
            height: context.tpIconSizes.md,
            theme: SvgTheme(
              currentColor: effectiveOpen ? cs.primary : cs.onSurfaceVariant,
            ),
          ),
          tooltip: commandTooltip(
            context,
            effectiveOpen ? l10n.sidebarPanelHidden : l10n.sidebarPanelVisible,
            CommandIds.toggleSidebar,
          ),
          color: effectiveOpen ? cs.primary : cs.onSurfaceVariant,
          backgroundColor: Colors.transparent,
          onTap: () {
            final layout = context.read<LayoutCubit>();
            if (effectiveOpen) {
              layout.setSidebarVisible(false);
              layout.clearNarrowLeftSuppressed();
            } else {
              layout.clearNarrowLeftSuppressed();
              layout.setSidebarVisible(true);
            }
          },
        );
      },
    );
  }
}

bool _desktopShellActionsFor(RuntimeContext? workContext) {
  if (workContext == null || kIsWeb) return false;
  return workContext.mode == StorageBackendMode.native ||
      workContext.mode == StorageBackendMode.wsl;
}

bool _remoteFileManagerActionsFor(RuntimeContext? workContext) {
  if (workContext == null || kIsWeb) return false;
  return workContext.mode == StorageBackendMode.ssh;
}

class WorkspaceShellTabRow extends StatelessWidget {
  const WorkspaceShellTabRow({
    super.key,
    required this.tabs,
    required this.activeIndex,
    this.onTabSelected,
    this.onTabClosed,
    this.onTabCloseOthers,
    this.onTabCloseRight,
    this.onTabCloseAll,
    this.onTabPin,
    this.onTabSplitRight,
    this.onTabSplitDown,
    this.tabDrag,
    this.onReorder,
    this.newChatButton,
    this.leading,
    this.trailing,
  });

  final List<TabInfo> tabs;
  final int activeIndex;
  final ValueChanged<int>? onTabSelected;
  final ValueChanged<int>? onTabClosed;
  final ValueChanged<int>? onTabCloseOthers;
  final ValueChanged<int>? onTabCloseRight;
  final ValueChanged<int>? onTabCloseAll;
  final ValueChanged<int>? onTabPin;

  /// Context-menu split entries (index-based like the close/pin callbacks).
  final ValueChanged<int>? onTabSplitRight;
  final ValueChanged<int>? onTabSplitDown;

  /// Drag-source wiring for the chips (split-group tab drags); null keeps the
  /// chips plain.
  final WorkspaceShellTabDrag? tabDrag;
  final ReorderCallback? onReorder;
  final Widget? newChatButton;
  final Widget? leading;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final toolsScope = WorkspaceToolsScope.maybeOf(context);
    final workContext = toolsScope?.tools?.context;
    final folderPaths = <String>[
      for (final folder in toolsScope?.effectiveFolders ?? const [])
        folder.path,
    ];
    final pathContext = workContext?.fs.pathContext;
    final desktopShellActions = _desktopShellActionsFor(workContext);
    final remoteFileManagerActions = _remoteFileManagerActionsFor(workContext);

    return TpTabStrip(
      metrics: TpTabStripMetrics.shell,
      showBottomBorder: true,
      itemCount: tabs.length,
      itemKey: (i) => ValueKey(tabs[i].id),
      onReorder: onReorder,
      leading: leading,
      inStripTrailing: newChatButton,
      trailing: trailing,
      itemBuilder: (context, i) {
        final tab = tabs[i];
        final workspaceRoot = tab.filePath == null
            ? null
            : resolveContainingWorkspaceRoot(
                tab.filePath!,
                folderPaths,
                pathContext: pathContext,
              );
        Widget chip = WorkbenchStripTabChip(
          kind: tab.kind ?? WorkbenchTabKind.session,
          tabId: tab.id,
          filePath: tab.filePath,
          workspaceRoot: workspaceRoot,
          desktopShellActions: desktopShellActions,
          remoteFileManagerActions: remoteFileManagerActions,
          workContext: workContext,
          sessionId: tab.sessionId,
          title: tab.title,
          working: tab.working,
          active: activeIndex >= 0 && i == activeIndex,
          preview: tab.preview,
          pinnable: tab.pinnable,
          pinned: tab.pinned,
          onTap: () => onTabSelected?.call(i),
          onClose: () => onTabClosed?.call(i),
          onCloseOthers: () => onTabCloseOthers?.call(i),
          onCloseRight: () => onTabCloseRight?.call(i),
          onCloseAll: () => onTabCloseAll?.call(i),
          onPin: tab.pinnable && onTabPin != null ? () => onTabPin!(i) : null,
          onSplitRight: onTabSplitRight != null
              ? () => onTabSplitRight!(i)
              : null,
          onSplitDown: onTabSplitDown != null ? () => onTabSplitDown!(i) : null,
          icon: tab.icon,
          cli: tab.cli,
          accentColor: tab.accentColor,
        );
        final drag = tabDrag;
        if (drag != null) {
          final dragTab = workbenchTabIdFromTabInfo(tab);
          if (dragTab != null) {
            chip = WorkbenchTabDraggable(
              tab: dragTab,
              sourceGroupId: drag.sourceGroupId,
              onDrop: (targetGroupId, zone) =>
                  drag.onDrop(dragTab, targetGroupId, zone),
              child: chip,
            );
          }
        }
        return chip;
      },
    );
  }
}

/// "+" action beside session tabs — opens New conversation / New terminal menu.
class WorkspaceShellNewChatButton extends StatefulWidget {
  const WorkspaceShellNewChatButton({
    required this.tooltip,
    required this.newConversationLabel,
    required this.newTerminalLabel,
    this.onNewConversation,
    this.onNewTerminal,
    super.key,
  });

  final String tooltip;
  final String newConversationLabel;
  final String newTerminalLabel;
  final VoidCallback? onNewConversation;
  final void Function(Offset anchor)? onNewTerminal;

  @override
  State<WorkspaceShellNewChatButton> createState() =>
      _WorkspaceShellNewChatButtonState();
}

class _WorkspaceShellNewChatButtonState
    extends State<WorkspaceShellNewChatButton> {
  final _anchorKey = GlobalKey();

  Future<void> _showMenu() async {
    final box = _anchorKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final anchor = box.localToGlobal(box.size.bottomLeft(Offset.zero));
    final selected = await showTpActionMenuFromSpecs<String>(
      context: context,
      globalPosition: anchor + const Offset(0, 4),
      specs: [
        TpActionMenuSpec.item(
          value: 'conversation',
          label: widget.newConversationLabel,
          icon: Icons.chat_bubble_outline_rounded,
        ),
        TpActionMenuSpec.item(
          value: 'terminal',
          label: widget.newTerminalLabel,
          icon: Icons.terminal_rounded,
        ),
      ],
    );
    if (!mounted || selected == null) return;
    switch (selected) {
      case 'conversation':
        widget.onNewConversation?.call();
      case 'terminal':
        widget.onNewTerminal?.call(anchor + const Offset(0, 4));
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled =
        widget.onNewConversation != null || widget.onNewTerminal != null;
    return KeyedSubtree(
      key: _anchorKey,
      child: TpIconButton(
        key: AppKeys.workspaceTabRowNewChatButton,
        icon: Icons.add_rounded,
        tooltip: widget.tooltip,
        compact: true,
        enabled: enabled,
        onTap: enabled ? () => unawaited(_showMenu()) : null,
      ),
    );
  }
}

/// App-host chip: domain menus / CLI / live session title around [TpTabChip].
class WorkbenchStripTabChip extends StatefulWidget {
  const WorkbenchStripTabChip({
    super.key,
    required this.title,
    required this.active,
    required this.onTap,
    required this.onClose,
    this.kind = WorkbenchTabKind.run,
    this.tabId = '',
    this.filePath,
    this.workspaceRoot,
    this.desktopShellActions = false,
    this.remoteFileManagerActions = false,
    this.workContext,
    this.menuSources,
    this.sessionId,
    this.onCloseOthers,
    this.onCloseRight,
    this.onCloseAll,
    this.onPin,
    this.onUnpin,
    this.onSplitRight,
    this.onSplitDown,
    this.onDoubleTap,
    this.working = false,
    this.preview = false,
    this.pinnable = false,
    this.pinned = false,
    this.icon = Icons.terminal_rounded,
    this.cli,
    this.accentColor,
  });

  final WorkbenchTabKind kind;
  final String tabId;
  final String? filePath;
  final String? workspaceRoot;
  final bool desktopShellActions;
  final bool remoteFileManagerActions;
  final RuntimeContext? workContext;
  final List<WorkbenchTabMenuSource>? menuSources;
  final String title;
  final String? sessionId;
  final bool working;
  final bool active;
  final bool preview;
  final bool pinnable;
  final bool pinned;
  final VoidCallback onTap;
  final VoidCallback onClose;
  final VoidCallback? onCloseOthers;
  final VoidCallback? onCloseRight;

  /// Closes every tab in the workspace's strip.
  final VoidCallback? onCloseAll;
  final VoidCallback? onPin;

  /// Unpins a pinned tab (pin icon / context menu).
  final VoidCallback? onUnpin;

  /// Context-menu "Split Right" (new sibling group to the right).
  final VoidCallback? onSplitRight;

  /// Context-menu "Split Down" (new sibling group below).
  final VoidCallback? onSplitDown;

  /// Double-tap: promote when preview, toggle pin otherwise.
  final VoidCallback? onDoubleTap;
  final IconData icon;
  final AgentIdentityRef? cli;
  final Color? accentColor;

  @override
  State<WorkbenchStripTabChip> createState() => WorkbenchStripTabChipState();
}

class WorkbenchStripTabChipState extends State<WorkbenchStripTabChip> {
  List<TpActionMenuSpec> _tabMenuSpecs(BuildContext menuContext) {
    final ctx = WorkbenchTabMenuContext(
      l10n: menuContext.l10n,
      buildContext: menuContext,
      kind: widget.kind,
      tabId: widget.tabId,
      filePath: widget.filePath,
      workspaceRoot: widget.workspaceRoot,
      pinnable: widget.pinnable,
      pinned: widget.pinned,
      desktopShellActions: widget.desktopShellActions,
      remoteFileManagerActions: widget.remoteFileManagerActions,
      workContext: widget.workContext,
      onClose: widget.onClose,
      onCloseOthers: widget.onCloseOthers,
      onCloseRight: widget.onCloseRight,
      onCloseAll: widget.onCloseAll,
      onPin: widget.onPin,
      onUnpin: widget.onUnpin,
      onSplitRight: widget.onSplitRight,
      onSplitDown: widget.onSplitDown,
    );
    return WorkbenchTabMenuComposer.compose(
      widget.menuSources ?? defaultWorkbenchTabMenuSources(),
      ctx,
    );
  }

  Future<void> _showTabContextMenuAtTap(TapDownDetails details) async {
    if (!mounted) return;
    await showTpActionMenuFromSpecsAtTap<Object>(
      context: context,
      tapDetails: details,
      specs: _tabMenuSpecs(context),
    );
  }

  Future<void> _showTabContextMenu(Offset globalPosition) async {
    if (!mounted) return;
    await showTpActionMenuFromSpecs<Object>(
      context: context,
      globalPosition: globalPosition,
      specs: _tabMenuSpecs(context),
    );
  }

  void _showTabContextMenuAtChipCenter() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final center = box.localToGlobal(
      Offset(box.size.width / 2, box.size.height / 2),
    );
    unawaited(_showTabContextMenu(center));
  }

  @override
  Widget build(BuildContext context) {
    final sessionId = widget.sessionId;
    final working = sessionId == null
        ? widget.working
        : context.select<ChatCubit, bool>(
            (c) => c.state.isSessionBusy(sessionId),
          );
    final waiting = sessionId == null
        ? false
        : context.select<AgentAttentionCubit, bool>(
            (c) => c.state.sessionHasWaiting(sessionId),
          );
    final l10n = context.l10n;
    final title = sessionId == null
        ? widget.title
        : context
              .select<ChatCubit, SessionRowContent>(
                (c) => SessionRowContent.fromChatState(c.state, sessionId),
              )
              .titleForPaint(l10n);
    final cs = Theme.of(context).colorScheme;
    final leaseCubit = sessionId == null
        ? null
        : context.read<ChatCubit>().seatLeaseCubit;
    // Session tabs inject the same indicator as the sidebar list; run/other
    // tabs keep TpTabChip's default CircularProgressIndicator.
    Widget chip({required bool backgroundRunning}) {
      final Widget? workingIndicator = sessionId == null
          ? null
          : SessionWorkingIndicator(
              working: working,
              waiting: waiting,
              backgroundRunning: backgroundRunning,
              size: 13,
              color: cs.primary,
              waitingColor: cs.tertiary,
            );
      return TpTabChip(
        title: title,
        tooltip: widget.filePath,
        active: widget.active,
        preview: widget.preview,
        pinned: widget.pinned,
        working: working || waiting || backgroundRunning,
        workingIndicator: workingIndicator,
        accentColor: widget.accentColor,
        onTap: widget.onTap,
        onClose: widget.onClose,
        onUnpin: widget.onUnpin,
        onDoubleTap: widget.onDoubleTap,
        onSecondaryTapDown: _showTabContextMenuAtTap,
        onLongPress: defaultTargetPlatform == TargetPlatform.android
            ? _showTabContextMenuAtChipCenter
            : null,
        leading: _WorkbenchStripLeading(cli: widget.cli, icon: widget.icon),
      );
    }

    if (leaseCubit == null || sessionId == null) {
      return chip(backgroundRunning: false);
    }
    return BlocBuilder<SeatLeaseCubit, SeatLeaseState>(
      bloc: leaseCubit,
      builder: (context, leaseState) => chip(
        backgroundRunning:
            !working && !waiting && leaseState.sessionHasLeases(sessionId),
      ),
    );
  }
}

class _WorkbenchStripLeading extends StatelessWidget {
  const _WorkbenchStripLeading({required this.cli, required this.icon});

  final AgentIdentityRef? cli;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final cliTool = cli;
    if (cliTool == null) {
      return Icon(icon, size: context.tpIconSizes.md);
    }
    final registry = CliToolRegistryScope.of(context);
    return CliBrandIcon(
      cli: cliTool,
      definition: registry.tryGet(cliTool),
      size: context.tpIconSizes.md,
      borderRadius: 4,
    );
  }
}

class WorkspaceShellActionsBar extends StatelessWidget {
  const WorkspaceShellActionsBar({super.key, required this.actions});

  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: cs.workspaceCard,
        border: Border(
          bottom: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5)),
        ),
      ),
      child: Row(
        children: [
          const Spacer(),
          Wrap(spacing: 6, children: actions),
        ],
      ),
    );
  }
}
