import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../cubits/app_provider_cubit.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import '../../services/provider_usage/managed_provider_cli_binding.dart';
import '../../widgets/app_provider/provider_credential_action_bar.dart';
import '../../widgets/cli/agent_catalog_scope.dart';

/// Login / import / revoke for `cli:` Managed Provider credential sources.
///
/// Binds to the entry's dedicated CLI provider row (`<cli>-mp-<entryId>`)
/// so login lands in that entry's isolated HOME.
class ManagedProviderOfficialCredentials extends StatefulWidget {
  const ManagedProviderOfficialCredentials({
    required this.cli,
    required this.rowId,
    required this.managedProviderId,
    required this.managedProviderName,
    super.key,
  });

  final AgentId cli;

  /// The entry's dedicated row id (`<cli>-mp-<entryId>`).
  final String rowId;
  final String managedProviderId;
  final String managedProviderName;

  @override
  State<ManagedProviderOfficialCredentials> createState() =>
      _ManagedProviderOfficialCredentialsState();
}

class _ManagedProviderOfficialCredentialsState
    extends State<ManagedProviderOfficialCredentials> {
  late final _binding = ManagedProviderCliBinding(
    registry: AgentCatalogScope.of(context),
  );

  /// Set after a successful sign-in on an entry that has not been saved yet.
  /// The dedicated row is created by the save path, so the badge reflects the
  /// local result until then.
  var _signedIn = false;

  AppProviderConfig? _dedicatedRow() {
    final cli = widget.cli;
    final rowId = widget.rowId.trim().isEmpty
        ? managedProviderCliRowId(cli, widget.managedProviderId)
        : widget.rowId.trim();
    final existing = context
        .read<AppProviderCubit>()
        .state
        .providersFor(cli)
        .where((row) => row.id == rowId)
        .firstOrNull;
    if (existing != null) return existing;
    return _binding.rowTemplateFor(
      cli,
      widget.managedProviderId,
      widget.managedProviderName,
    );
  }

  /// Resolves the latest row (persisted or transient) without creating one.
  Future<AppProviderConfig?> _currentProvider() async => _dedicatedRow();

  void _onActionCompleted(
    CredentialActionResult result,
    ProviderCredentialActionKind kind,
  ) {
    if (!result.ok || !mounted) return;
    switch (kind) {
      case ProviderCredentialActionKind.login:
      case ProviderCredentialActionKind.importGlobal:
      case ProviderCredentialActionKind.importFile:
      case ProviderCredentialActionKind.importDirectory:
        setState(() => _signedIn = true);
      case ProviderCredentialActionKind.revoke:
        setState(() => _signedIn = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final row = _dedicatedRow();
    if (row == null) return const SizedBox.shrink();
    return BlocBuilder<AppProviderCubit, AppProviderState>(
      builder: (context, state) {
        final cli = row.cli;
        final rowId = row.id;
        final existing = state
            .providersFor(cli)
            .where((item) => item.id == rowId)
            .firstOrNull;
        final provider = existing ?? row;
        // A row created by a login on an unsaved entry is not persisted; show
        // the sign-in result locally until the entry save creates the row.
        final effectiveProvider = existing == null && _signedIn
            ? provider.copyWith(
                credentialStatus: 'ready',
                credentialUpdatedAt: DateTime.now().millisecondsSinceEpoch,
              )
            : provider;
        return ProviderCredentialActionBar(
          key: const Key('managed-provider-official-credentials'),
          provider: effectiveProvider,
          ensureSaved: _currentProvider,
          persistProvider: existing != null,
          onActionCompleted: _onActionCompleted,
        );
      },
    );
  }
}
