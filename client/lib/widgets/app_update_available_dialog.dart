import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../cubits/app_update_cubit.dart';
import '../l10n/l10n_extensions.dart';
import '../models/app_release_info.dart';
import '../router/app_router.dart';
import '../utils/ui/changelog_parser.dart';

/// Popup shown when [AppUpdateCubit] surfaces a newer release (e.g. on the
/// startup auto-check). Drives download/install through the shared cubit so the
/// dialog can be dismissed while the download continues in the background.
class AppUpdateAvailableDialog extends StatefulWidget {
  const AppUpdateAvailableDialog({super.key, required this.release});

  final AppReleaseInfo release;

  @override
  State<AppUpdateAvailableDialog> createState() =>
      _AppUpdateAvailableDialogState();
}

class _AppUpdateAvailableDialogState extends State<AppUpdateAvailableDialog> {
  bool _changelogExpanded = false;
  final _changelogScrollController = ScrollController();

  @override
  void dispose() {
    _changelogScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    final changelogs = ChangelogData.parseMarkdownContent(
      widget.release.releaseNotes,
      defaultSectionTitle: l10n.app.updateChangelogDefaultSection,
    );

    return BlocBuilder<AppUpdateCubit, AppUpdateState>(
      builder: (context, state) {
        final busy =
            state.status == AppUpdateStatus.downloading ||
            state.status == AppUpdateStatus.installing;

        return TpDialog(
          maxWidth: 420,
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TpDialogHeader(title: l10n.app.updateDialogTitle),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 8),
                      _versionRow(context, state, styles, cs),
                      if (changelogs.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        _changelog(context, changelogs, styles, cs),
                      ],
                      if (state.errorMessage != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          state.errorMessage!,
                          style: styles.smColored(cs.error),
                        ),
                      ],
                      const SizedBox(height: 20),
                      _actions(context, state, busy),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _versionRow(
    BuildContext context,
    AppUpdateState state,
    TpTextStyles styles,
    ColorScheme cs,
  ) {
    return Row(
      children: [
        Expanded(
          child: _versionColumn(
            context.l10n.aboutCurrentVersion,
            state.currentVersionLabel.isEmpty ? '—' : state.currentVersionLabel,
            CrossAxisAlignment.start,
            styles,
            cs,
            highlight: false,
          ),
        ),
        Icon(Icons.arrow_forward, color: cs.onSurfaceVariant),
        Expanded(
          child: _versionColumn(
            context.l10n.app.updateLatestVersion,
            widget.release.version.toString(),
            CrossAxisAlignment.end,
            styles,
            cs,
            highlight: true,
          ),
        ),
      ],
    );
  }

  Widget _versionColumn(
    String label,
    String value,
    CrossAxisAlignment align,
    TpTextStyles styles,
    ColorScheme cs, {
    required bool highlight,
  }) {
    return Column(
      crossAxisAlignment: align,
      children: [
        Text(label, style: styles.mdColored(cs.onSurfaceVariant)),
        const SizedBox(height: 4),
        Text(
          value,
          style: styles.mdSemiboldColored(
            highlight ? cs.primary : cs.onSurface,
          ),
        ),
      ],
    );
  }

  Widget _changelog(
    BuildContext context,
    List<ChangelogEntry> changelogs,
    TpTextStyles styles,
    ColorScheme cs,
  ) {
    return Theme(
      data: Theme.of(context).copyWith(
        dividerColor: Colors.transparent,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
      ),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        shape: const Border(),
        collapsedShape: const Border(),
        title: Text(
          context.l10n.app.updateChangelogTitle,
          style: styles.smColored(cs.onSurfaceVariant),
        ),
        collapsedIconColor: cs.onSurfaceVariant,
        iconColor: cs.onSurfaceVariant,
        trailing: Icon(
          _changelogExpanded ? Icons.expand_less : Icons.expand_more,
          color: cs.onSurfaceVariant,
          size: context.tpIconSizes.md,
        ),
        onExpansionChanged: (v) => setState(() => _changelogExpanded = v),
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: Scrollbar(
              controller: _changelogScrollController,
              child: SingleChildScrollView(
                controller: _changelogScrollController,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final entry in changelogs) ...[
                      ChangelogData.buildChangelogItem(context, entry),
                      const SizedBox(height: 12),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _actions(BuildContext context, AppUpdateState state, bool busy) {
    final l10n = context.l10n;
    final cubit = context.read<AppUpdateCubit>();

    if (busy) {
      // Download continues on the shared cubit; let the user step away.
      return Align(
        alignment: Alignment.centerRight,
        child: TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.app.updateDownloadInBackground),
        ),
      );
    }

    final hasError = state.errorMessage != null;
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (widget.release.htmlUrl.isNotEmpty)
          TextButton(
            onPressed: () => _open(widget.release.htmlUrl),
            child: Text(l10n.app.updateViewRelease),
          ),
        if (!hasError)
          TextButton(
            onPressed: () {
              cubit.skipPromptedVersion();
              Navigator.of(context).pop();
            },
            child: Text(l10n.app.updateSkipVersion),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.app.updateLater),
        ),
        FilledButton.icon(
          onPressed: () => cubit.downloadAndInstall(
            copy: AppUpdateDownloadCopy(
              title: l10n.app.updateNewVersion(
                version: widget.release.version.toString(),
              ),
              downloadingSubtitle: l10n.app.updateDownloading,
              installingSubtitle: l10n.app.updateInstalling,
            ),
          ),
          icon: const Icon(Icons.download_outlined),
          label: Text(l10n.app.updateDownloadInstall),
        ),
      ],
    );
  }

  Future<void> _open(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

/// Shows [AppUpdateAvailableDialog] on the root navigator. The [AppUpdateCubit]
/// must already be provided above the router (it is, in `app_shell`).
class AppUpdateAvailableDialogHelper {
  static bool _isOpen = false;

  static Future<void> show(AppReleaseInfo release) async {
    if (_isOpen) return;
    final context = appRouter.routerDelegate.navigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    _isOpen = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (_) => BlocProvider.value(
          value: context.read<AppUpdateCubit>(),
          child: AppUpdateAvailableDialog(release: release),
        ),
      );
    } finally {
      _isOpen = false;
    }
  }
}
