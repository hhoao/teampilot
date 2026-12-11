import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../cubits/app_provider_cubit.dart';
import '../../cubits/llm_config_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../services/app/platform_utils.dart';
import '../../utils/ui/app_keys.dart';
import '../../widgets/app_provider/app_provider_detail_panel.dart';
import '../../widgets/app_provider/app_provider_form_sheet.dart';
import '../../widgets/app_provider/provider_cli_install_gate.dart';
import '../../widgets/settings/workspace_hub_shell.dart';
import '../../widgets/settings/workspace_pane_header.dart';
import '../../widgets/settings/workspace_pane_insets.dart';
import 'llm_config_helpers.dart';
import 'llm_config_routes.dart';
import 'llm_app_provider_models_panel.dart';
import 'llm_providers_list_content.dart';
import 'llm_providers_tab_content.dart';

export 'llm_config_routes.dart';

class LlmConfigWorkspace extends StatelessWidget {
  const LlmConfigWorkspace({
    this.initialCli,
    this.showAddProviderOnOpen = false,
    this.showHeading = true,
    this.embedded = false,
    super.key,
  });

  final AgentId? initialCli;
  final bool showAddProviderOnOpen;
  final bool showHeading;

  /// When true, skip page inset — parent (home) already applied
  /// [WorkspacePaneInsets.page].
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final cli = initialCli;
    if (cli != null &&
        context.read<AppProviderCubit>().state.selectedCli != cli) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          context.read<AppProviderCubit>().setSelectedCli(cli);
        }
      });
    }
    final l10n = context.l10n;
    final controller = context.watch<LlmConfigCubit>();
    final body = useAndroidHubNavigation(context)
        ? LlmProvidersListContent(controller: controller, hubStyle: true)
        : LlmProvidersTabContent(
            controller: controller,
            showAddProviderOnOpen: showAddProviderOnOpen,
          );

    final column = Column(
      key: AppKeys.llmConfigWorkspace,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showHeading)
          WorkspacePaneHeader(title: l10n.appProvider.catalogLabel),
        Expanded(child: body),
      ],
    );
    if (embedded) return column;
    return Padding(padding: WorkspacePaneInsets.page, child: column);
  }
}

/// Android: full-screen provider configuration.
class LlmProviderConfigPage extends StatelessWidget {
  const LlmProviderConfigPage({
    required this.cli,
    required this.providerName,
    super.key,
  });

  final AgentId cli;
  final String providerName;

  @override
  Widget build(BuildContext context) {
    final appCubit = context.watch<AppProviderCubit>();
    if (appCubit.state.selectedCli != cli) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          context.read<AppProviderCubit>().setSelectedCli(cli);
        }
      });
    }
    final provider = appCubit.state
        .providersFor(cli)
        .where((p) => p.id == providerName)
        .firstOrNull;

    if (appCubit.state.selectedId != providerName) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        appCubit.selectProvider(providerName);
      });
    }

    return WorkspaceSectionPage(
      pageKey: AppKeys.llmProviderDetail,
      child: provider == null
          ? Center(child: Text('${context.l10n.missingProvider} $providerName'))
          : AppProviderDetailPanel(
              provider: provider,
              onEdit: () =>
                  context.push(llmProviderEditRoute(cli, provider.id)),
              onDelete: () async {
                await confirmDeleteAppProvider(context, provider.id);
                if (context.mounted) {
                  context.go(llmCliRoute(cli));
                }
              },
              onShowModels: () {
                if (AgentCatalogScope.of(context)
                        .capability<ProviderCapability>(provider.cli)
                        ?.hasModelPanel ==
                    true) {
                  context.push(llmProviderModelsRoute(cli, provider.id));
                }
              },
            ),
    );
  }
}

class LlmProviderAddPage extends StatelessWidget {
  const LlmProviderAddPage({required this.cli, super.key});

  final AgentId cli;

  @override
  Widget build(BuildContext context) {
    final appCubit = context.read<AppProviderCubit>();
    if (context.watch<AppProviderCubit>().state.selectedCli != cli) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          context.read<AppProviderCubit>().setSelectedCli(cli);
        }
      });
    }

    return WorkspaceSectionPage(
      pageKey: AppKeys.llmProviderDetail,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: ProviderCliInstallGate(
          cli: cli,
          child: AppProviderFormPage(
            cli: cli,
            registry: AgentCatalogScope.of(context),
            onCliChanged: (nextCli) => context.go(llmProviderAddRoute(nextCli)),
            onCancel: () => context.go(llmCliRoute(cli)),
            onSaved: (submit) async {
              final saved = await saveNewAppProvider(
                context,
                submit.draft,
                presetId: submit.presetId,
              );
              if (!context.mounted || saved == null) return;
              appCubit.selectProvider(saved.id);
              context.go(llmProviderConfigRoute(saved.cli, saved.id));
            },
          ),
        ),
      ),
    );
  }
}

class LlmProviderEditPage extends StatelessWidget {
  const LlmProviderEditPage({
    required this.cli,
    required this.providerName,
    super.key,
  });

  final AgentId cli;
  final String providerName;

  @override
  Widget build(BuildContext context) {
    final appCubit = context.watch<AppProviderCubit>();
    final provider = appCubit.state
        .providersFor(cli)
        .where((p) => p.id == providerName)
        .firstOrNull;

    return WorkspaceSectionPage(
      pageKey: AppKeys.llmProviderDetail,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: provider == null
            ? Center(
                child: Text('${context.l10n.missingProvider} $providerName'),
              )
            : AppProviderFormPage(
                cli: cli,
                registry: AgentCatalogScope.of(context),
                existing: provider,
                onCancel: () =>
                    context.go(llmProviderConfigRoute(cli, provider.id)),
                onSaved: (submit) async {
                  final saved = await saveExistingAppProvider(
                    context,
                    provider,
                    draft: submit.draft,
                  );
                  if (!context.mounted || !saved) return;
                  context.go(llmProviderConfigRoute(cli, provider.id));
                },
              ),
      ),
    );
  }
}

/// Android: models for one provider.
class LlmProviderModelsPage extends StatelessWidget {
  const LlmProviderModelsPage({
    required this.cli,
    required this.providerName,
    super.key,
  });

  final AgentId cli;
  final String providerName;

  @override
  Widget build(BuildContext context) {
    final appCubit = context.watch<AppProviderCubit>();
    final provider = appCubit.state
        .providersFor(cli)
        .where((p) => p.id == providerName)
        .firstOrNull;

    return WorkspaceSectionPage(
      pageKey: AppKeys.llmProviderModels,
      child: provider == null
          ? Center(child: Text('${context.l10n.missingProvider} $providerName'))
          : LlmAppProviderModelsPanel(
              provider: provider,
              onBack: () => context.pop(),
            ),
    );
  }
}
