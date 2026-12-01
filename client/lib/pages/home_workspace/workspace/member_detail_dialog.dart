import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../cubits/cli_presets_cubit.dart';
import '../../../cubits/member_config_cubit.dart';
import '../../../l10n/l10n_extensions.dart';
import '../../../models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../models/workspace.dart';
import '../../../models/workspace_launch_context.dart';
import '../../../pages/home_workspace/workspace/member_config_directory_opener.dart';
import '../../../services/cli/member_config/member_config_detail.dart';
import '../../../services/chat/session/session_lifecycle_service.dart';
import '../../../widgets/cli/agent_catalog_scope.dart';
import '../../../services/storage/home_storage.dart';
import '../../../services/storage/runtime_context.dart';
import '../home_workspace_content_header.dart';
import 'package:shared_ui/shared_ui.dart';

/// Opens the read-only member config detail dialog.
Future<void> showMemberDetailDialog(
  BuildContext context, {
  required String workspaceId,
  required String sessionId,
  required TeamProfile team,
  required TeamMemberConfig member,
  SessionLifecycleService? lifecycle,
  AppSession? session,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => BlocProvider(
      create: (_) {
        final storage = context.read<HomeStorage>();
        final globalPresets = context.read<CliPresetsCubit>().state.presets;
        final cubit = MemberConfigCubit(
          storage: storage,
          registry: AgentCatalogScope.of(context),
        );
        unawaited(() async {
          RuntimeContext? workContext;
          if (lifecycle != null && session != null) {
            workContext = await lifecycle.launchWorkContext(
              WorkspaceLaunchContext(
                session: session,
                workspace: Workspace(
                  workspaceId: workspaceId,
                  folders: session.folders,
                  createdAt: 0,
                ),
                usesPosixPaths: storage.usesPosixPaths,
              ),
              memberId: member.id,
            );
          }
          await cubit.load(
            workspaceId: workspaceId,
            sessionId: sessionId,
            team: team,
            member: member,
            workContext: workContext,
            globalPresets: globalPresets,
          );
        }());
        return cubit;
      },
      child: _MemberDetailDialog(memberName: member.name),
    ),
  );
}

class _MemberDetailDialog extends StatelessWidget {
  const _MemberDetailDialog({required this.memberName});
  final String memberName;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<MemberConfigCubit>().state;
    final l10n = context.l10n;

    Widget body;
    switch (state.status) {
      case MemberConfigStatus.loaded:
        final detail = state.detail!;
        body = MemberDetailDialogBody(
          memberName: memberName,
          detail: detail,
          onOpenInFileManager: detail.resolvedDir.isNotEmpty
              ? () => openMemberConfigDirectory(
                  context,
                  path: detail.resolvedDir,
                  workContext: state.workContext,
                )
              : null,
        );
      case MemberConfigStatus.error:
        body = Center(child: Text(l10n.member.detailLoadError));
      case MemberConfigStatus.idle:
      case MemberConfigStatus.loading:
        body = const Center(child: CircularProgressIndicator());
    }

    return TpDialog(maxWidth: 840, maxHeight: 720, child: body);
  }
}

/// Pure presentational body (no cubit) so it is trivially widget-testable.
class MemberDetailDialogBody extends StatefulWidget {
  const MemberDetailDialogBody({
    required this.memberName,
    required this.detail,
    this.onOpenInFileManager,
    super.key,
  });

  final String memberName;
  final MemberConfigDetail detail;
  final VoidCallback? onOpenInFileManager;

  @override
  State<MemberDetailDialogBody> createState() => _MemberDetailDialogBodyState();
}

class _MemberDetailDialogBodyState extends State<MemberDetailDialogBody> {
  int _selectedTabIndex = 0;

  bool _hasWarning(String section) =>
      widget.detail.warnings.any((w) => w.section == section);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final detail = widget.detail;

    if (!detail.hasConfig) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpDialogHeader(title: l10n.member.detailTitle),
          const SizedBox(height: 24),
          Text(l10n.member.detailEmpty, textAlign: TextAlign.center),
        ],
      );
    }

    final tabs = <String>[
      l10n.member.detailTabOverview,
      l10n.member.detailTabSkills,
      l10n.member.detailTabMcp,
      l10n.member.detailTabPlugins,
      l10n.member.detailTabSettings,
    ];

    Widget tabContent;
    switch (_selectedTabIndex) {
      case 0:
        tabContent = _OverviewTab(detail: detail);
      case 1:
        tabContent = _ListTab(
          empty: l10n.member.detailSectionEmpty,
          hasWarning: _hasWarning('skills'),
          items: [
            for (final s in detail.skills)
              (title: s.name, subtitle: s.description),
          ],
        );
      case 2:
        tabContent = _ListTab(
          empty: l10n.member.detailSectionEmpty,
          hasWarning: _hasWarning('mcp'),
          items: [
            for (final m in detail.mcpServers)
              (title: m.name, subtitle: m.summary),
          ],
        );
      case 3:
        tabContent = _ListTab(
          empty: l10n.member.detailSectionEmpty,
          hasWarning: _hasWarning('plugins'),
          items: [
            for (final pl in detail.plugins)
              (title: pl.name, subtitle: pl.version),
          ],
        );
      case 4:
        tabContent = _ListTab(
          empty: l10n.member.detailSectionEmpty,
          hasWarning: _hasWarning('settings'),
          items: [
            for (final e in detail.settings) (title: e.key, subtitle: e.value),
          ],
        );
      default:
        tabContent = const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TpDialogHeader(
          title: '${l10n.member.detailTitle} · ${widget.memberName}',
          showDividerBelow: false,
        ),
        HomeContentTabBar(
          tabs: tabs,
          selectedIndex: _selectedTabIndex,
          onSelect: (i) => setState(() => _selectedTabIndex = i),
        ),
        Divider(
          height: 1,
          color: Theme.of(
            context,
          ).colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
        Expanded(
          child: tabContent
              .animate(key: ValueKey('member-detail-tab-$_selectedTabIndex'))
              .fadeIn(duration: 180.ms, curve: Curves.easeOut)
              .slideX(
                begin: 0.025,
                end: 0,
                duration: 220.ms,
                curve: Curves.easeOutCubic,
              ),
        ),
        if (widget.onOpenInFileManager != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.folder_open, size: 18),
                label: Text(l10n.member.detailOpenInFileManager),
                onPressed: widget.onOpenInFileManager,
              ),
            ),
          ),
      ],
    );
  }
}

class _OverviewTab extends StatelessWidget {
  const _OverviewTab({required this.detail});
  final MemberConfigDetail detail;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final source = detail.sourceLayer == MemberConfigSourceLayer.team
        ? l10n.member.detailSourceTeam
        : l10n.member.detailSourceRuntime;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (detail.sourceLayer == MemberConfigSourceLayer.team)
          Card(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(source, style: TpTextStyles.of(context).md),
            ),
          ),
        const SizedBox(height: 8),
        _kv(context, 'CLI', detail.cli.value),
        if (detail.provider.isNotEmpty)
          _kv(context, 'Provider', detail.provider),
        if (detail.model.isNotEmpty) _kv(context, 'Model', detail.model),
        _kv(context, 'CONFIG_DIR', detail.resolvedDir),
      ],
    );
  }

  Widget _kv(BuildContext context, String k, String v) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(k, style: TpTextStyles(theme).mutedMd),
          ),
          Expanded(child: SelectableText(v, style: TpTextStyles(theme).md)),
        ],
      ),
    );
  }
}

class _ListTab extends StatelessWidget {
  const _ListTab({
    required this.items,
    required this.empty,
    this.hasWarning = false,
  });
  final List<({String title, String subtitle})> items;
  final String empty;
  final bool hasWarning;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final content = items.isEmpty
        ? Center(child: Text(empty, style: TpTextStyles(theme).md))
        : ListView.builder(
            itemCount: items.length,
            itemBuilder: (_, i) => Material(
              color: Colors.transparent,
              child: ListTile(
                title: Text(items[i].title, style: TpTextStyles(theme).md),
                subtitle: items[i].subtitle.isEmpty
                    ? null
                    : Text(
                        items[i].subtitle,
                        style: TpTextStyles(theme).mutedSm,
                      ),
              ),
            ),
          );
    if (!hasWarning) return content;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: cs.errorContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: 18,
                color: cs.onErrorContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.member.detailLoadError,
                  style: TpTextStyles.of(
                    context,
                  ).mdColored(cs.onErrorContainer),
                ),
              ),
            ],
          ),
        ),
        Expanded(child: content),
      ],
    );
  }
}
