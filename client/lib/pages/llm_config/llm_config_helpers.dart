import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../cubits/app_provider_cubit.dart';
import '../../cubits/managed_provider_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../services/provider_usage/managed_provider_catalog.dart';
import '../../services/provider_usage/managed_provider_provisioner.dart';
import '../../widgets/app_toast/app_toast.dart';
import '../../widgets/cli/agent_catalog_scope.dart';
import 'package:shared_ui/shared_ui.dart';

/// Saves a new provider row and provisions the balance & usage entries the
/// originating agent preset declares for it. Returns the stored row, or null
/// when the save was blocked (e.g. locked vault).
Future<AppProviderConfig?> saveNewAppProvider(
  BuildContext context,
  AppProviderConfig draft, {
  required String presetId,
}) async {
  final appCubit = context.read<AppProviderCubit>();

  final existing = appCubit.state.providersFor(draft.cli);
  final baseId = draft.id.trim().isNotEmpty
      ? draft.id.trim()
      : AppProviderCubit.slugifyId(draft.name);
  final sameId = existing.where((p) => p.id == baseId).firstOrNull;
  // Keep a form-assigned id (also the row a form-side login already created
  // with its credentials). The display name stays editable, so it must not be
  // part of the identity check: renaming after login has to update that row,
  // not bump to a fresh id whose credentials were never written.
  final id =
      sameId == null ||
          (sameId.cli == draft.cli && sameId.category == draft.category)
      ? baseId
      : AppProviderCubit.uniqueId(baseId, existing.map((p) => p.id));
  final provider = draft.copyWith(id: id, name: draft.name.trim());

  final saved = await appCubit.upsertProvider(
    provider,
    captureVaultCredentials: true,
  );
  if (!saved) {
    if (context.mounted) {
      AppToast.show(
        context,
        message: context.l10n.vault.lockedSaveBlocked,
        variant: TpToastVariant.error,
      );
    }
    return null;
  }
  final savedRow =
      appCubit.state.providersFor(draft.cli).where((p) => p.id == id).firstOrNull ??
      provider;
  final provisioner = _managedProvisioner(context);
  if (provisioner != null) {
    await provisioner.provisionForSavedProvider(
      appProviderPresetId: presetId,
      savedRow: savedRow,
    );
  }
  return savedRow;
}

/// Retires the balance & usage entries that read from [row] before the row is
/// deleted, so no usage entry outlives its credential source.
Future<void> retireManagedProvidersForRow(
  BuildContext context,
  AppProviderConfig row,
) async {
  await _managedProvisioner(context)?.retireForDeletedRow(
    deletedCli: row.cli,
    deletedRowId: row.id,
  );
}

/// Null when the host did not mount the managed-provider catalog (narrow
/// test wraps); saving an app provider then simply provisions nothing.
ManagedProviderProvisioner? _managedProvisioner(BuildContext context) {
  final registry = context.getInheritedWidgetOfExactType<AgentCatalogScope>()
      ?.registry;
  if (registry == null) return null;
  final ManagedProviderCubit cubit;
  try {
    cubit = context.read<ManagedProviderCubit>();
  } on ProviderNotFoundException {
    return null;
  }
  return ManagedProviderProvisioner(
    catalog: ManagedProviderCatalog(registry: registry),
    cubit: cubit,
  );
}

Future<bool> saveExistingAppProvider(
  BuildContext context,
  AppProviderConfig existing, {
  required AppProviderConfig draft,
}) async {
  final appCubit = context.read<AppProviderCubit>();
  final saved = await appCubit.upsertProvider(
    draft.copyWith(id: existing.id, cli: existing.cli),
    captureVaultCredentials: true,
  );
  if (!saved && context.mounted) {
    AppToast.show(
      context,
      message: context.l10n.vault.lockedSaveBlocked,
      variant: TpToastVariant.error,
    );
  }
  return saved;
}

Future<void> confirmDeleteAppProvider(BuildContext context, String id) async {
  final l10n = context.l10n;
  final provider = context
      .read<AppProviderCubit>()
      .state
      .providers
      .where((p) => p.id == id)
      .firstOrNull;
  final label = provider?.name ?? id;
  final hasCredentials = provider?.hasCredentialsReady ?? false;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => TpDialog(
      maxWidth: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpDialogHeader(
            title: l10n.delete.provider,
            onClose: () => Navigator.pop(ctx, false),
          ),
          const SizedBox(height: 16),
          Text(
            hasCredentials
                ? l10n.delete.providerWithCredentialsConfirm(name: label)
                : l10n.delete.providerConfirm(name: label),
          ),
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
  if (confirmed == true && context.mounted) {
    if (provider != null) {
      await retireManagedProvidersForRow(context, provider);
    }
    if (context.mounted) {
      await context.read<AppProviderCubit>().deleteProvider(id);
    }
  }
}
