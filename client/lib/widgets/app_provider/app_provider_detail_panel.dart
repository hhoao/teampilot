import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shared_ui/shared_ui.dart';
import '../app_toast/app_toast.dart';

import '../../theme/app_fonts.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../cubits/app_provider_cubit.dart';
import '../../l10n/agent_localization.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import '../cli/agent_catalog_scope.dart';
import '../../services/provider/credential_binding.dart';
import '../../theme/workspace_surface_layers.dart';
import 'provider_brand_icon.dart';

import 'provider_credential_action_bar.dart';
import 'provider_credential_messages.dart';

class AppProviderDetailPanel extends StatelessWidget {
  const AppProviderDetailPanel({
    required this.provider,
    required this.onEdit,
    required this.onDelete,
    required this.onShowModels,
    super.key,
  });

  final AppProviderConfig provider;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onShowModels;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final registry = AgentCatalogScope.of(context);
    final styles = TpTextStyles.of(context);
    final requiresKey = provider.requiresApiKey;
    final display = registry.capability<ProviderCapability>(provider.cli);
    final modelCount = display?.showModelCount == true
        ? providerModelCount(provider)
        : 0;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ProviderBrandIcon.fromConfig(
                provider,
                size: 40,
                borderRadius: 10,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(provider.name, style: styles.lgBold),
                    if (_credentialCapability(
                          provider,
                          registry,
                        )?.appliesTo(provider) ==
                        true)
                      ProviderCredentialStatusBadge(
                        cli: provider.cli,
                        ready: provider.credentialStatus == 'ready',
                      ),
                  ],
                ),
              ),
              if (display?.hasModelPanel == true)
                TextButton.icon(
                  onPressed: onShowModels,
                  icon: Icon(Icons.hub_outlined, size: context.tpIconSizes.md),
                  label: Text(l10n.provider.listModelCount(count: modelCount)),
                ),
              TpIconButton(
                icon: Icons.edit_outlined,
                tooltip: l10n.edit.provider,
                onTap: onEdit,
              ),
              TpIconButton(
                icon: Icons.delete_outline,
                tooltip: l10n.delete.providerTooltip,
                onTap: onDelete,
              ),
            ],
          ),
          Text(provider.id, style: styles.mutedSm),
          const SizedBox(height: 16),
          if (provider.websiteUrl.isNotEmpty)
            _InfoRow(
              label: l10n.appProvider.website,
              value: provider.websiteUrl,
            ),
          if (provider.notes.isNotEmpty)
            _InfoRow(label: l10n.notes, value: provider.notes),
          if (requiresKey && provider.baseUrl.isNotEmpty)
            _InfoRow(label: l10n.baseUrl, value: provider.baseUrl),
          if (provider.defaultModel.isNotEmpty)
            _InfoRow(label: l10n.defaultModel, value: provider.defaultModel),
          if (_bindingCapability(provider, registry)?.appliesTo(provider) ==
              true)
            BlocBuilder<AppProviderCubit, AppProviderState>(
              buildWhen: (prev, next) {
                final before = prev
                    .providersFor(provider.cli)
                    .where((p) => p.id == provider.id)
                    .firstOrNull;
                final after = next
                    .providersFor(provider.cli)
                    .where((p) => p.id == provider.id)
                    .firstOrNull;
                return before?.config != after?.config ||
                    before?.updatedAt != after?.updatedAt;
              },
              builder: (context, state) {
                final current =
                    state
                        .providersFor(provider.cli)
                        .where((p) => p.id == provider.id)
                        .firstOrNull ??
                    provider;
                return Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: _bindingCapability(current, registry)!
                      .buildCredentialBindingSection(
                        context,
                        ProviderCredentialBindingSectionProps(
                          value: resolveCredentialBinding(
                            current,
                            registry: registry,
                          ),
                          title: providerCredentialBindingText(
                            context.l10n,
                            current.cli,
                            _bindingCapability(current, registry)!,
                            'credentialBinding',
                            registry: registry,
                          ),
                          linkedLabel: providerCredentialBindingText(
                            context.l10n,
                            current.cli,
                            _bindingCapability(current, registry)!,
                            'credentialBindingLinked',
                            registry: registry,
                          ),
                          isolatedLabel: providerCredentialBindingText(
                            context.l10n,
                            current.cli,
                            _bindingCapability(current, registry)!,
                            'credentialBindingIsolated',
                            registry: registry,
                          ),
                          linkedHint: providerCredentialBindingHintText(
                            context.l10n,
                            current.cli,
                            'credentialBindingLinkedHint',
                            registry: registry,
                          ),
                          isolatedHint: providerCredentialBindingHintText(
                            context.l10n,
                            current.cli,
                            'credentialBindingIsolatedHint',
                            registry: registry,
                          ),
                          onChanged: (binding) {
                            context
                                .read<AppProviderCubit>()
                                .setProviderCredentialBinding(current, binding);
                          },
                        ),
                      ),
                );
              },
            ),
          const SizedBox(height: 24),
          ProviderCredentialActionBar(provider: provider),
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(child: Text(l10n.jsonPreview, style: styles.mdSnug)),
              _ProviderJsonPreviewCopyButton(provider: provider),
            ],
          ),
          const SizedBox(height: 8),
          _ProviderJsonPreview(provider: provider),
        ],
      ),
    );
  }
}

/// Builds masked JSON off the UI thread so first paint stays fast.
class _ProviderJsonPreview extends StatefulWidget {
  const _ProviderJsonPreview({required this.provider});

  final AppProviderConfig provider;

  @override
  State<_ProviderJsonPreview> createState() => _ProviderJsonPreviewState();
}

class _ProviderJsonPreviewState extends State<_ProviderJsonPreview> {
  static const _generator = ToolConfigGenerator();
  String? _json;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _scheduleLoad();
  }

  @override
  void didUpdateWidget(covariant _ProviderJsonPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.provider.updatedAt != widget.provider.updatedAt ||
        oldWidget.provider.id != widget.provider.id) {
      _scheduleLoad();
    }
  }

  void _scheduleLoad() {
    final generation = ++_loadGeneration;
    setState(() => _json = null);
    Future<void>.microtask(() {
      if (!mounted || generation != _loadGeneration) return;
      final json =
          AgentCatalogScope.of(context)
                  .capability<ProviderCapability>(widget.provider.cli)
                  ?.usesLlmConfigJsonPreview ==
              true
          ? _generator
                .buildFlashskyaiLlmConfig(widget.provider)
                .toMaskedJsonString()
          : const JsonEncoder.withIndent(
              '  ',
            ).convert(_maskedProviderJson(widget.provider));
      if (!mounted || generation != _loadGeneration) return;
      setState(() => _json = json);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final json = _json;
    final textStyle = appMonoTextStyle(
      context,
      base: TpTextStyles.of(context).sm,
    );
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: workspaceCodeDecoration(cs),
      child: json == null
          ? const SizedBox(
              height: 120,
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          : SingleChildScrollView(child: Text(json, style: textStyle)),
    );
  }
}

/// Copy action kept outside the preview subtree so layout stays on cheap [Text].
class _ProviderJsonPreviewCopyButton extends StatefulWidget {
  const _ProviderJsonPreviewCopyButton({required this.provider});

  final AppProviderConfig provider;

  @override
  State<_ProviderJsonPreviewCopyButton> createState() =>
      _ProviderJsonPreviewCopyButtonState();
}

class _ProviderJsonPreviewCopyButtonState
    extends State<_ProviderJsonPreviewCopyButton> {
  static const _generator = ToolConfigGenerator();

  Future<void> _copy(BuildContext context) async {
    final json =
        AgentCatalogScope.of(context)
                .capability<ProviderCapability>(widget.provider.cli)
                ?.usesLlmConfigJsonPreview ==
            true
        ? _generator
              .buildFlashskyaiLlmConfig(widget.provider)
              .toMaskedJsonString()
        : const JsonEncoder.withIndent(
            '  ',
          ).convert(_maskedProviderJson(widget.provider));
    await Clipboard.setData(ClipboardData(text: json));
    if (!context.mounted) return;
    AppToast.show(
      context,
      message: context.l10n.extension.commandCopied,
      variant: TpToastVariant.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    return TpIconButton(
      icon: Icons.content_copy_outlined,
      tooltip: context.l10n.copy,
      onTap: () => _copy(context),
    );
  }
}

Map<String, Object?> _maskedProviderJson(AppProviderConfig provider) {
  final json = Map<String, Object?>.from(provider.toJson());
  if ((json['apiKey'] as String? ?? '').isNotEmpty) {
    json['apiKey'] = '***';
  }
  return json;
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 100,
            child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: GestureDetector(
              onLongPress: () {
                Clipboard.setData(ClipboardData(text: value));
              },
              child: Text(value),
            ),
          ),
        ],
      ),
    );
  }
}

/// Bridges FlashskyAI models UI to [AppProviderCubit].
class AppProviderModelsBridge extends StatelessWidget {
  const AppProviderModelsBridge({
    required this.provider,
    required this.child,
    super.key,
  });

  final AppProviderConfig provider;
  final Widget Function(
    BuildContext context,
    LlmConfig config,
    Future<void> Function(Map<String, LlmModelConfig> models) onSave,
  )
  child;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<AppProviderCubit>();
    final config = cubit.llmConfigFor(provider);
    return child(
      context,
      config,
      (models) => cubit.updateModels(provider.cli, provider.id, models),
    );
  }
}

ProviderCapability? _credentialCapability(
  AppProviderConfig provider,
  AgentCapabilityCatalog registry,
) {
  return registry.capability<ProviderCapability>(provider.cli);
}

ProviderCapability? _bindingCapability(
  AppProviderConfig provider,
  AgentCapabilityCatalog registry,
) {
  final capability = registry.capability<ProviderCapability>(provider.cli);
  if (capability == null || !capability.supportsCredentialBinding) return null;
  return capability;
}
