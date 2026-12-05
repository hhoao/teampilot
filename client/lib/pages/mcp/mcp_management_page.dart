import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';
import '../../widgets/app_toast/app_toast.dart';

import '../../cubits/discovery_settings_cubit.dart';
import '../../cubits/mcp_cubit.dart';
import '../../cubits/mcp_discovery_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/mcp_catalog_listing.dart';
import '../../models/mcp_server.dart';
import '../../services/app/platform_utils.dart';
import '../../services/mcp/mcp_listing_install_service.dart';
import '../../widgets/home_storage_scope.dart';
import '../../utils/ui/app_keys.dart';
import '../../widgets/settings/workspace_section_host.dart';
import '../../widgets/settings/workspace_section_nav_item.dart';
import '../../widgets/settings/workspace_section_navigation.dart';
import 'mcp_discovery_section.dart';
import 'mcp_editor_dialog.dart';
import 'mcp_installed_section.dart';
import 'mcp_registries_section.dart';

IconData mcpSectionIcon(McpSection section) => switch (section) {
  McpSection.installed => Icons.dns_outlined,
  McpSection.discovery => Icons.travel_explore_outlined,
  McpSection.registries => Icons.source_outlined,
};

enum McpSection implements WorkspaceSectionDescriptor {
  installed,
  discovery,
  registries;

  @override
  String get routeSegment => name;

  @override
  String routePath(String basePath) => '$basePath/$routeSegment';

  @override
  String title(AppLocalizations l10n) => switch (this) {
    McpSection.installed => l10n.mcp.navInstalled,
    McpSection.discovery => l10n.mcp.navDiscovery,
    McpSection.registries => l10n.mcp.navRegistries,
  };

  @override
  IconData get icon => mcpSectionIcon(this);
}

extension McpSectionRoute on McpSection {
  String routePath() => '/mcp/$routeSegment';
}

void navigateMcpSection(BuildContext context, McpSection target) {
  navigateWorkspaceRoute(context, McpSectionRoute(target).routePath());
}

class McpManagementPage extends StatefulWidget {
  const McpManagementPage({
    required this.section,
    this.onSelectSection,
    this.embedded = false,
    super.key,
  });

  final McpSection section;

  /// When set, section switches call this instead of route navigation — lets
  /// the page be embedded (e.g. in the workspace home) with local-state nav.
  final void Function(McpSection target)? onSelectSection;

  /// When true, skip page inset — parent (home) already applied
  /// [WorkspacePaneInsets.page].
  final bool embedded;

  @override
  State<McpManagementPage> createState() => _McpManagementPageState();
}

class _McpManagementPageState extends State<McpManagementPage> {
  late final McpDiscoveryCubit _discoveryCubit;
  late final McpListingInstallService _listingInstall;

  @override
  void initState() {
    super.initState();
    _discoveryCubit = McpDiscoveryCubit(
      storage: homeStorageOf(context),
      discoverySettings: context.read<DiscoverySettingsCubit>(),
    );
    _listingInstall = McpListingInstallService(storage: homeStorageOf(context));
    context.read<McpCubit>().loadAll();
  }

  @override
  void dispose() {
    _discoveryCubit.close();
    _listingInstall.close();
    super.dispose();
  }

  Future<void> _openAdd() async {
    final cubit = context.read<McpCubit>();
    final beforeIds = {for (final server in cubit.state.servers) server.id};
    final ok = await showMcpEditorDialog(context, cubit: cubit);
    if (!mounted || ok != true) return;
    for (final server in cubit.state.servers) {
      if (!beforeIds.contains(server.id) && server.enabled) {
        await cubit.probeOne(server.id);
      }
    }
  }

  Future<void> _openEdit(McpServer server) async {
    final cubit = context.read<McpCubit>();
    final ok = await showMcpEditorDialog(
      context,
      cubit: cubit,
      existing: server,
    );
    if (!mounted || ok != true) return;
    final updated = cubit.state.servers
        .where((item) => item.id == server.id)
        .firstOrNull;
    if (updated != null && updated.enabled) {
      await cubit.probeOne(updated.id);
    }
  }

  Future<void> _addFromListing(McpCatalogListing listing) async {
    final cubit = context.read<McpCubit>();
    final existing = cubit.state.servers
        .where((s) => s.id == listing.id)
        .toList();
    if (existing.isNotEmpty) {
      await _openEdit(existing.first);
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final draft = await _listingInstall.draftFromListing(listing, now: now);
    if (!mounted) return;
    final ok = await cubit.upsert(draft);
    if (!mounted) return;
    if (ok) {
      AppToast.show(
        context,
        message: context.l10n.mcp.catalogAdded,
        variant: TpToastVariant.success,
      );
      return;
    }
    final message = cubit.state.errorMessage;
    if (message != null) {
      AppToast.show(context, message: message, variant: TpToastVariant.error);
      await _openEdit(draft);
    }
  }

  Future<void> _importFromMachine() async {
    final cubit = context.read<McpCubit>();
    final l10n = context.l10n;
    final preview = await cubit.previewImport();
    if (!mounted) return;
    if (preview.isEmpty) {
      AppToast.show(
        context,
        message: l10n.mcp.importEmpty,
        variant: TpToastVariant.warning,
      );
      return;
    }

    final overwrite = await showDialog<bool>(
      context: context,
      builder: (ctx) => TpDialog(
        maxWidth: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TpDialogHeader(title: l10n.mcp.importExisting),
            const SizedBox(height: 16),
            Text(
              l10n.mcp.importSummary(
                added: preview.newServers.length,
                conflicts: preview.conflicts.length,
              ),
            ),
            TpDialogActions(
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(l10n.cancel),
                ),
                if (preview.conflicts.isNotEmpty)
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: Text(l10n.mcp.importOverwrite),
                  ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(l10n.confirm),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    final ok = await cubit.applyImport(
      preview,
      overwriteConflicts: overwrite == true,
    );
    if (!mounted || !ok) return;
    AppToast.show(
      context,
      message: l10n.mcp.importDone,
      variant: TpToastVariant.success,
    );
  }

  Future<void> _confirmDelete(McpServer server) async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => TpDialog(
        maxWidth: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TpDialogHeader(title: l10n.mcp.deleteConfirm),
            const SizedBox(height: 16),
            Text(server.name),
            TpDialogActions(
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(l10n.cancel),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(l10n.delete.delete),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (ok == true && mounted) {
      await context.read<McpCubit>().delete(server.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<McpCubit, McpState>(
      listenWhen: (a, b) =>
          a.errorMessage != b.errorMessage && b.errorMessage != null,
      listener: (context, state) {
        if (!context.mounted || state.errorMessage == null) return;
        AppToast.show(
          context,
          message: state.errorMessage!,
          variant: TpToastVariant.error,
        );
        context.read<McpCubit>().clearError();
      },
      builder: (context, state) {
        void select(McpSection target) => widget.onSelectSection != null
            ? widget.onSelectSection!(target)
            : navigateMcpSection(context, target);
        final sectionBody = switch (widget.section) {
          McpSection.installed => McpInstalledSection(
            state: state,
            onImport: _importFromMachine,
            onAdd: _openAdd,
            onEdit: _openEdit,
            onDelete: _confirmDelete,
            onGoDiscovery: () => select(McpSection.discovery),
            onOAuthConnected: () {},
          ),
          McpSection.discovery => BlocProvider.value(
            value: _discoveryCubit,
            child: McpDiscoverySection(
              onAddListing: _addFromListing,
              onGoRegistries: () => select(McpSection.registries),
            ),
          ),
          McpSection.registries => const McpRegistriesSection(),
        };

        return WorkspaceAdaptiveSectionPage(
          pageKey: AppKeys.mcpWorkspace,
          title: context.l10n.mcp.navTitle,
          subtitle: context.l10n.mcp.subtitle,
          showSubtitle: false,
          embedded: widget.embedded,
          compactSectionTabs: true,
          items: [
            for (final s in McpSection.values)
              WorkspaceSectionNavItem(
                label: s.title(context.l10n),
                icon: mcpSectionIcon(s),
                selected: s == widget.section,
                onSelect: () => select(s),
              ),
          ],
          body: sectionBody,
        );
      },
    );
  }
}
