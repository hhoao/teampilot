import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';
import '../widgets/app_toast/app_toast.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/app_update_config.dart';
import '../cubits/app_update_cubit.dart';
import '../l10n/l10n_extensions.dart';
import '../pages/system/log_config_workspace.dart';
import '../pages/onboarding/onboarding_gate.dart';
import '../utils/ui/app_keys.dart';
import '../widgets/settings/workspace_pane_header.dart';

/// About / app update section inside [ConfigWorkspace] (desktop split or Android hub).
class AboutConfigWorkspace extends StatefulWidget {
  const AboutConfigWorkspace({
    this.showHeading = true,
    this.onViewLogs,
    super.key,
  });

  final bool showHeading;

  /// Overrides the default modal log viewer for the logs button.
  final VoidCallback? onViewLogs;

  @override
  State<AboutConfigWorkspace> createState() => _AboutConfigWorkspaceState();
}

class _AboutConfigWorkspaceState extends State<AboutConfigWorkspace> {
  @override
  void initState() {
    super.initState();
    context.read<AppUpdateCubit>().loadPreferences();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showHeading) WorkspacePaneHeader(title: l10n.aboutTitle),
        Expanded(
          child: BlocConsumer<AppUpdateCubit, AppUpdateState>(
            listener: (context, state) {
              if (state.status == AppUpdateStatus.upToDate) {
                AppToast.show(
                  context,
                  message: l10n.app.updateUpToDate,
                  variant: TpToastVariant.success,
                );
              }
            },
            builder: (context, state) {
              return SingleChildScrollView(
                child: TpCard.outlined(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TpPreferenceRow(
                        title: l10n.aboutCurrentVersion,
                        subtitle: state.currentVersionLabel.isEmpty
                            ? l10n.aboutVersionLoading
                            : state.currentVersionLabel,
                        trailing: _VersionUpdateActions(state: state),
                        showDividerBelow: true,
                      ),
                      TpPreferenceRow(
                        title: l10n.app.updateAutoCheck,
                        subtitle: l10n.app.updateAutoCheckHint,
                        trailing: Switch(
                          key: AppKeys.aboutAutoCheckUpdatesSwitch,
                          value: state.autoCheckEnabled,
                          onChanged: (value) => context
                              .read<AppUpdateCubit>()
                              .setAutoCheckEnabled(value),
                        ),
                        showDividerBelow: true,
                      ),
                      if (state.availableRelease != null) ...[
                        TpPreferenceStack(
                          title: l10n.app.updateNewVersion(
                            version: state.availableRelease!.version.toString(),
                          ),
                          subtitle: state.availableRelease!.assetName,
                          body: _ReleaseNotesPreview(
                            notes: state.availableRelease!.releaseNotes,
                          ),
                          showDividerBelow: true,
                        ),
                      ],
                      if (state.errorMessage != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                          child: Text(
                            state.errorMessage!,
                            style: TpTextStyles.of(context).smColored(cs.error),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          children: [
                            if (state.status == AppUpdateStatus.available ||
                                state.availableRelease != null)
                              FilledButton.tonalIcon(
                                key: AppKeys.aboutDownloadInstallButton,
                                onPressed: state.isBusy
                                    ? null
                                    : () => context
                                          .read<AppUpdateCubit>()
                                          .downloadAndInstall(
                                            copy: AppUpdateDownloadCopy(
                                              title: l10n.app.updateNewVersion(
                                                version: state
                                                    .availableRelease!
                                                    .version
                                                    .toString(),
                                              ),
                                              downloadingSubtitle:
                                                  l10n.app.updateDownloading,
                                              installingSubtitle:
                                                  l10n.app.updateInstalling,
                                            ),
                                          ),
                                icon: Icon(Icons.download_outlined),
                                label: Text(l10n.app.updateDownloadInstall),
                              ),
                            if (state.availableRelease?.htmlUrl.isNotEmpty ==
                                true)
                              TextButton(
                                onPressed: () => _openReleasePage(
                                  state.availableRelease!.htmlUrl,
                                ),
                                child: Text(l10n.app.updateViewRelease),
                              ),
                            TextButton(
                              onPressed: () => resetOnboardingWizard(context),
                              child: Text(l10n.onboarding.rerunSetup),
                            ),
                            OutlinedButton.icon(
                              key: AppKeys.configLogsSectionButton,
                              onPressed: () {
                                final onViewLogs = widget.onViewLogs;
                                if (onViewLogs != null) {
                                  onViewLogs();
                                  return;
                                }
                                showLogViewerDialog(context);
                              },
                              icon: Icon(Icons.article_outlined),
                              label: Text(l10n.log.viewerTitle),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _openReleasePage(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

class _VersionUpdateActions extends StatelessWidget {
  const _VersionUpdateActions({required this.state});

  final AppUpdateState state;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final checking = state.status == AppUpdateStatus.checking;

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.end,
      children: [
        TextButton(
          key: AppKeys.aboutGitHubButton,
          onPressed: () => _openUrl(appUpdateGitHubRepoPageUrl()),
          child: Text(l10n.aboutGitHub),
        ),
        TextButton(
          key: AppKeys.aboutViewReleasesButton,
          onPressed: () => _openUrl(appUpdateGitHubReleasesPageUrl()),
          child: Text(l10n.app.updateViewReleases),
        ),
        FilledButton(
          key: AppKeys.aboutCheckUpdatesButton,
          onPressed: state.isBusy
              ? null
              : () => context.read<AppUpdateCubit>().checkForUpdates(),
          child: checking
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(l10n.app.updateCheck),
        ),
      ],
    );
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

class _ReleaseNotesPreview extends StatelessWidget {
  const _ReleaseNotesPreview({required this.notes});

  final String notes;

  @override
  Widget build(BuildContext context) {
    final text = notes.trim();
    if (text.isEmpty) {
      return const SizedBox.shrink();
    }
    final preview = text.length > 600 ? '${text.substring(0, 600)}…' : text;
    return SelectableText(preview, style: TpTextStyles.of(context).sm);
  }
}
