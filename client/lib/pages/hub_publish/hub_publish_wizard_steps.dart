import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n_extensions.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../services/hub_publish/hub_publish_record_store.dart';
import '../../widgets/github/github_device_flow_panel.dart';
import 'package:shared_ui/shared_ui.dart';

/// Auth step: GitHub Device Flow or advanced PAT via [GithubDeviceFlowPanel].
class HubPublishAuthStep extends StatelessWidget {
  const HubPublishAuthStep({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      key: const Key('hub-publish-auth'),
      children: [
        Text(l10n.hub.publishAuthHint),
        const SizedBox(height: 12),
        const GithubDeviceFlowPanel(
          showAdvancedPat: true,
          showDisconnect: false,
          purposeText: null,
        ),
      ],
    );
  }
}

/// Metadata step: slug, name, description, category, author; tags for experts.
class HubPublishMetadataStep extends StatelessWidget {
  const HubPublishMetadataStep({
    super.key,
    required this.kind,
    required this.slugController,
    required this.nameController,
    required this.descriptionController,
    required this.categoryController,
    required this.authorController,
    required this.tagsController,
  });

  final HubPublishKind kind;
  final TextEditingController slugController;
  final TextEditingController nameController;
  final TextEditingController descriptionController;
  final TextEditingController categoryController;
  final TextEditingController authorController;
  final TextEditingController tagsController;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final isExpert = kind == HubPublishKind.expert;
    return Column(
      key: const Key('hub-publish-metadata'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('hub-publish-slug'),
          controller: slugController,
          decoration: InputDecoration(
            labelText: l10n.hub.publishSlugLabel,
            hintText: l10n.hub.publishSlugHint,
          ),
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('hub-publish-name'),
          controller: nameController,
          decoration: InputDecoration(labelText: l10n.name),
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 12),
        Builder(
          builder: (context) {
            final bodyStyle = TpTextStyles.of(context).md;
            return TpTextarea(
              key: const Key('hub-publish-description'),
              controller: descriptionController,
              decoration: InputDecoration(
                labelText: l10n.expert.editorDescription,
              ),
              minHeight: tpTextareaHeightForLines(bodyStyle, lines: 2),
              maxHeight: tpTextareaHeightForLines(bodyStyle, lines: 4),
            );
          },
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('hub-publish-category'),
          controller: categoryController,
          decoration: InputDecoration(labelText: l10n.expert.editorCategory),
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('hub-publish-author'),
          controller: authorController,
          decoration: InputDecoration(labelText: l10n.hub.publishAuthorLabel),
          textInputAction: TextInputAction.next,
        ),
        if (isExpert) ...[
          const SizedBox(height: 12),
          TextField(
            key: const Key('hub-publish-tags'),
            controller: tagsController,
            decoration: InputDecoration(
              labelText: l10n.expert.editorTags,
              hintText: l10n.expert.editorTagsHint,
            ),
          ),
        ],
      ],
    );
  }
}

/// Team-only gates: remap local experts; list non-portable deps.
class HubPublishGatesStep extends StatelessWidget {
  const HubPublishGatesStep({
    super.key,
    required this.localExpertKeys,
    required this.nonPortableIds,
    required this.remap,
    required this.candidates,
    required this.onRemapChanged,
  });

  final List<String> localExpertKeys;
  final List<String> nonPortableIds;
  final Map<String, String> remap;
  final List<DiscoverableMember> candidates;
  final void Function(String localKey, String publishedKey) onRemapChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    return Column(
      key: const Key('hub-publish-gates'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (localExpertKeys.isNotEmpty) ...[
          Text(
            key: const Key('hub-publish-local-expert-blocked'),
            l10n.hub.publishLocalExpertHint,
          ),
          const SizedBox(height: 12),
          for (final localKey in localExpertKeys) ...[
            Text(localKey, style: TpTextStyles.of(context).mutedSm),
            const SizedBox(height: 6),
            _buildRemapSelect(context, localKey, l10n),
            const SizedBox(height: 12),
          ],
        ],
        if (nonPortableIds.isNotEmpty) ...[
          Text(
            key: const Key('hub-publish-non-portable'),
            l10n.hub.publishNonPortableHint,
            style: TpTextStyles.of(context).mdColored(cs.error),
          ),
          const SizedBox(height: 8),
          for (final id in nonPortableIds)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text('• $id'),
            ),
        ],
        if (localExpertKeys.isEmpty && nonPortableIds.isEmpty)
          Text(l10n.hub.publishGatesClear),
      ],
    );
  }

  Widget _buildRemapSelect(
    BuildContext context,
    String localKey,
    AppLocalizations l10n,
  ) {
    final labels = {for (final c in candidates) c.key: c.name};
    return TpSelect<String>(
      key: Key('hub-publish-remap-$localKey'),
      items: labels.keys.toList(),
      initialItem: remap[localKey],
      searchable: false,
      hintText: l10n.hub.publishRemapLabel,
      itemLabel: (k) => labels[k] ?? k,
      decoration: TpSelectDecorations.themed(context),
      onChanged: (value) {
        if (value == null) return;
        onRemapChanged(localKey, value);
      },
    );
  }
}

/// Confirm summary before calling publish.
class HubPublishConfirmStep extends StatelessWidget {
  const HubPublishConfirmStep({
    super.key,
    required this.kind,
    required this.slug,
    required this.name,
    required this.category,
    required this.author,
    required this.error,
    required this.busy,
  });

  final HubPublishKind kind;
  final String slug;
  final String name;
  final String category;
  final String author;
  final String? error;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    return Column(
      key: const Key('hub-publish-confirm'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.hub.publishConfirmHint),
        const SizedBox(height: 12),
        _row(context, l10n.hub.publishSlugLabel, slug),
        _row(context, l10n.name, name),
        if (category.isNotEmpty)
          _row(context, l10n.expert.editorCategory, category),
        if (author.isNotEmpty)
          _row(context, l10n.hub.publishAuthorLabel, author),
        _row(
          context,
          l10n.hub.publishKindLabel,
          kind == HubPublishKind.expert
              ? l10n.hub.publishKindExpert
              : l10n.hub.publishKindTeam,
        ),
        if (busy) ...[
          const SizedBox(height: 16),
          const Center(child: CircularProgressIndicator()),
        ],
        if (error != null) ...[
          const SizedBox(height: 12),
          Text(
            error!,
            key: const Key('hub-publish-error'),
            style: TpTextStyles.of(context).mdColored(cs.error),
          ),
        ],
      ],
    );
  }

  Widget _row(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 100,
            child: Text(label, style: TpTextStyles.of(context).mdSemibold),
          ),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }
}

/// Success step showing the opened PR URL.
class HubPublishSuccessStep extends StatelessWidget {
  const HubPublishSuccessStep({
    super.key,
    required this.prUrl,
    required this.onCopy,
    required this.onOpen,
  });

  final String prUrl;
  final VoidCallback onCopy;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      key: const Key('hub-publish-success'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.hub.publishSuccessHint),
        const SizedBox(height: 12),
        SelectableText(prUrl, key: const Key('hub-publish-pr-url')),
        const SizedBox(height: 12),
        Row(
          children: [
            TextButton.icon(
              onPressed: onCopy,
              icon: const Icon(Icons.copy, size: 18),
              label: Text(l10n.hub.publishCopyLink),
            ),
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: onOpen,
              icon: const Icon(Icons.open_in_new, size: 18),
              label: Text(l10n.hub.publishOpenPr),
            ),
          ],
        ),
      ],
    );
  }
}
