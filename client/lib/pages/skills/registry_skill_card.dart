import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/l10n_extensions.dart';
import '../../models/registry_skill_entry.dart';
import '../../widgets/github_details_button.dart';

class RegistrySkillCard extends StatelessWidget {
  const RegistrySkillCard({
    super.key,
    required this.entry,
    required this.installed,
    required this.busy,
    required this.onInstall,
  });

  final RegistrySkillEntry entry;
  final bool installed;
  final bool busy;
  final VoidCallback onInstall;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    final metrics = entry.metrics;

    return TpCatalogListCard(
      showTags: false,
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: ColoredBox(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
          child: Center(
            child: Icon(
              Icons.auto_awesome_outlined,
              size: 20,
              color: cs.onSurface.withValues(alpha: 0.4),
            ),
          ),
        ),
      ),
      title: entry.name,
      source: entry.sourceLabel,
      description: entry.description,
      emptyDescription: l10n.skills.catalogCardNoDescription,
      adoption: TpCatalogMetricView(
        icon: Icons.download_outlined,
        label: l10n.skills.catalogAdoption,
        value: metrics.adoptionCount?.toString(),
        missingValueTooltip: l10n.catalog.metricMissingTooltip,
      ),
      rating: TpCatalogMetricView(
        icon: Icons.star_border,
        label: l10n.catalog.metricRating,
        value: metrics.rating?.toStringAsFixed(1),
        missingValueTooltip: l10n.catalog.metricMissingTooltip,
      ),
      actions: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GithubDetailsButton(
            url: entry.detailsUrl,
            label: l10n.skills.cardDetails,
          ),
          if (installed)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                l10n.skills.cardInstalled,
                style: styles.smSemiboldColored(const Color(0xFF15803D)),
              ),
            )
          else
            FilledButton.tonal(
              onPressed: busy ? null : onInstall,
              child: busy
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(
                      entry.isInstalledDirectly
                          ? l10n.skills.cardInstall
                          : l10n.skills.marketplaceAddRepo,
                    ),
            ),
        ],
      ),
    );
  }
}
