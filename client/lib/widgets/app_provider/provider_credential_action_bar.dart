import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:path/path.dart' as p;
import 'package:shared_ui/shared_ui.dart';
import '../app_toast/app_toast.dart';

import '../../cubits/app_provider_cubit.dart';
import '../../cubits/session_preferences_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../services/cli/cli_display_name.dart';
import '../../services/cli/cli_executable_resolver.dart';
import '../../services/provider/provider_login_executable.dart';
import '../../services/remote/remote_cli_readiness.dart';
import '../../services/storage/runtime_context.dart';
import '../../utils/logging/logger.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import '../home_storage_scope.dart';
import '../../utils/debounce/debounce.dart';
import 'provider_credential_messages.dart';
import 'provider_credential_device_code_dialog.dart';

/// Registry-driven login / import actions for official account providers.
class ProviderCredentialActionBar extends StatefulWidget {
  const ProviderCredentialActionBar({
    required this.provider,
    this.ensureSaved,
    this.persistProvider = true,
    this.onActionCompleted,
    super.key,
  });

  final AppProviderConfig provider;

  /// Resolves the provider row before credential IO (required on add form).
  final Future<AppProviderConfig?> Function()? ensureSaved;

  /// When false, credential IO runs against [provider] without persisting it.
  /// Managed-provider dedicated rows are created by the entry save path, so a
  /// login on an unsaved entry must not add a provider config as a side effect.
  final bool persistProvider;

  /// Reports the outcome of a credential action to the host widget.
  final void Function(
    CredentialActionResult result,
    ProviderCredentialActionKind kind,
  )?
  onActionCompleted;

  @override
  State<ProviderCredentialActionBar> createState() =>
      _ProviderCredentialActionBarState();
}

class _ProviderCredentialActionBarState
    extends State<ProviderCredentialActionBar> {
  var _running = false;
  var _deviceDialogOpen = false;

  ProviderCapability? _capability(BuildContext context) {
    return AgentCatalogScope.of(
      context,
    ).capability<ProviderCapability>(widget.provider.cli);
  }

  @override
  Widget build(BuildContext context) {
    final registry = AgentCatalogScope.of(context);
    final capability = registry.capability<ProviderCapability>(
      widget.provider.cli,
    );
    if (capability == null || !capability.appliesTo(widget.provider)) {
      return const SizedBox.shrink();
    }

    final l10n = context.l10n;
    final ready = widget.provider.credentialStatus == 'ready';
    final specs = capability.actionsFor(widget.provider).where((spec) {
      if (ready && !spec.showWhenReady) return false;
      if (!ready && spec.kind == ProviderCredentialActionKind.revoke) {
        return widget.provider.credentialUpdatedAt > 0;
      }
      return true;
    });

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          capability.credentialSectionTitleKey == null
              ? cliDisplayName(widget.provider.cli, l10n, registry: registry)
              : l10n.providerCredentialText(
                  capability.credentialSectionTitleKey!,
                ),
          style: TpTextStyles.of(context).mdSemiboldTightSnug,
        ),
        const SizedBox(width: 8),
        ProviderCredentialStatusBadge(cli: widget.provider.cli, ready: ready),
        Expanded(
          child: BlocListener<AppProviderCubit, AppProviderState>(
            listenWhen: (previous, current) =>
                previous.credentialLoginProviderId !=
                    current.credentialLoginProviderId ||
                previous.credentialLoginDeviceCode !=
                    current.credentialLoginDeviceCode,
            listener: _onCredentialLoginState,
            child: Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final spec in specs)
                  _actionButton(context, capability: capability, spec: spec),
              ],
            ),
          ),
        ),
      ],
    );
  }

  bool _isWaitingForDeviceCode(AppProviderState state) {
    return state.credentialLoginProviderId == widget.provider.id &&
        (state.credentialLoginDeviceCode ?? '').isNotEmpty;
  }

  void _onCredentialLoginState(BuildContext context, AppProviderState state) {
    final waiting = _isWaitingForDeviceCode(state);
    if (waiting && !_deviceDialogOpen) {
      _deviceDialogOpen = true;
      unawaited(_openDeviceCodeDialog(context));
      return;
    }
    if (!waiting && _deviceDialogOpen && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _openDeviceCodeDialog(BuildContext context) async {
    final cubit = context.read<AppProviderCubit>();
    await ProviderCredentialDeviceCodeDialog.show(context, cubit: cubit);
    if (mounted) _deviceDialogOpen = false;
  }

  Widget _actionButton(
    BuildContext context, {
    required ProviderCapability capability,
    required ProviderCredentialActionSpec spec,
  }) {
    final label = providerCredentialActionLabel(context.l10n, spec);
    final onPressed = _running
        ? null
        : throttledOnPressed(
            'provider_cred_${widget.provider.cli.value}_${spec.kind.name}_${widget.provider.id}',
            () => _runAction(capability, spec.kind),
          );

    if (spec.primary) {
      return FilledButton.tonal(
        onPressed: onPressed,
        child: _running
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(label),
      );
    }
    if (spec.kind == ProviderCredentialActionKind.revoke) {
      return TextButton(
        onPressed: onPressed,
        child: _running ? const SizedBox.shrink() : Text(label),
      );
    }
    return OutlinedButton(
      onPressed: onPressed,
      child: _running
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Text(label),
    );
  }

  String _actionLabel(
    BuildContext context,
    AppProviderConfig provider,
    ProviderCredentialActionKind kind,
  ) {
    final capability = _capability(context);
    if (capability != null) {
      for (final spec in capability.actionsFor(provider)) {
        if (spec.kind == kind) {
          return providerCredentialActionLabel(context.l10n, spec);
        }
      }
    }
    return kind.name;
  }

  Future<void> _runAction(
    ProviderCapability capability,
    ProviderCredentialActionKind kind,
  ) async {
    if (_running) return;
    setState(() => _running = true);
    final l10n = context.l10n;
    try {
      var provider = widget.provider;
      final ensureSaved = widget.ensureSaved;
      if (ensureSaved != null) {
        final saved = await ensureSaved();
        if (!mounted) return;
        if (saved == null) {
          AppToast.show(
            context,
            message: l10n.provider.name,
            variant: TpToastVariant.error,
          );
          return;
        }
        provider = saved;
      }

      if (kind == ProviderCredentialActionKind.importFile) {
        await _importFile(provider);
        return;
      }
      if (kind == ProviderCredentialActionKind.importDirectory) {
        await _importDirectory(provider);
        return;
      }
      if (kind == ProviderCredentialActionKind.revoke) {
        await _confirmRevoke(provider);
        return;
      }

      if (kind == ProviderCredentialActionKind.login &&
          capability is InteractiveCliLoginCapability) {
        final completed = await _runInteractiveLogin(
          capability as InteractiveCliLoginCapability,
          provider,
        );
        if (completed != true || !mounted) return;
      }

      final cubit = context.read<AppProviderCubit>();
      final actionResult = await cubit.runProviderCredentialAction(
        provider: provider,
        kind: kind,
        replace: _replaceExistingCredentials(kind),
        homeDirectory: homeStorageOf(context).home,
        persistProvider: widget.persistProvider,
      );
      if (!mounted) return;
      _showResult(actionResult, kind);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  /// Shows the CLI's own login terminal (no non-interactive login command).
  Future<bool?> _runInteractiveLogin(
    InteractiveCliLoginCapability capability,
    AppProviderConfig provider,
  ) async {
    final intent = _resolveLaunchIntent(provider.cli);
    // The login child runs on the home plane (local, SSH, or Termux), so the
    // executable must be resolved there — a local-only check would reject a
    // CLI that is installed on the remote home.
    final homeContext = homeStorageOf(context).context;
    final readiness = homeContext.mode == StorageBackendMode.ssh
        ? context.read<RemoteCliReadinessService>()
        : null;
    final executable = await resolveProviderLoginExecutable(
      mode: homeContext.mode,
      fallback: intent.executable,
      resolveLocal: () => CliSpawnPath().tryResolve(intent.executable),
      probeRemote: readiness == null
          ? null
          : () => readiness.probe(target: homeContext.target, cli: provider.cli),
    );
    if (!mounted) return false;
    if (executable == null) {
      AppLogger.instance.w(
        'Provider sign-in: cannot start '
        '"${intent.executable}" (${intent.origin.name}). ${intent.diagnostics}',
      );
      AppToast.show(
        context,
        message: context.l10n.provider.credentialsCliNotFound(
          cliName: cliDisplayName(
            provider.cli,
            context.l10n,
            registry: AgentCatalogScope.of(context),
          ),
        ),
        variant: TpToastVariant.error,
      );
      return false;
    }
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => capability.buildLoginDialog(
        context,
        provider: provider,
        executable: executable,
      ),
    );
  }

  /// The preferences plane is absent in tests and in the standalone form, so
  /// fall back to capability resolution instead of a hand-built command name.
  CliExecutableResolution _resolveLaunchIntent(AgentId cli) {
    final registry = AgentCatalogScope.of(context);
    try {
      return context.read<SessionPreferencesCubit>().resolveLaunch(cli);
    } on ProviderNotFoundException {
      return CliExecutableResolver(
        registry: registry,
        userPathFor: (_) => '',
        discoveredPathFor: (_) => '',
      ).resolve(cli);
    }
  }

  Future<void> _importFile(AppProviderConfig provider) async {
    final capability = _capability(context);
    if (capability == null) return;
    final result = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['json'],
      dialogTitle: _actionLabel(
        context,
        provider,
        ProviderCredentialActionKind.importFile,
      ),
    );
    final pickedPath = result?.path;
    if (pickedPath == null || pickedPath.trim().isEmpty || !mounted) return;
    final path = capability.normalizeCredentialImportPath(
      kind: ProviderCredentialActionKind.importFile,
      path: pickedPath,
    );
    final cubit = context.read<AppProviderCubit>();
    final actionResult = await cubit.runProviderCredentialAction(
      provider: provider,
      kind: ProviderCredentialActionKind.importFile,
      pickedPath: path,
      replace: true,
      persistProvider: widget.persistProvider,
    );
    if (!mounted) return;
    _showResult(actionResult, ProviderCredentialActionKind.importFile);
  }

  Future<void> _importDirectory(AppProviderConfig provider) async {
    final capability = _capability(context);
    if (capability == null) return;
    final dialogTitle = _actionLabel(
      context,
      provider,
      ProviderCredentialActionKind.importDirectory,
    );
    final directory = await FilePicker.getDirectoryPath(
      dialogTitle: dialogTitle,
    );
    if (directory != null && directory.trim().isNotEmpty) {
      final path = capability.normalizeCredentialImportPath(
        kind: ProviderCredentialActionKind.importDirectory,
        path: p.normalize(directory.trim()),
      );
      if (!mounted) return;
      final cubit = context.read<AppProviderCubit>();
      final actionResult = await cubit.runProviderCredentialAction(
        provider: provider,
        kind: ProviderCredentialActionKind.importDirectory,
        pickedPath: path,
        replace: true,
        persistProvider: widget.persistProvider,
      );
      if (!mounted) return;
      _showResult(actionResult, ProviderCredentialActionKind.importDirectory);
      return;
    }

    final result = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['json'],
      dialogTitle: dialogTitle,
    );
    final pickedPath = result?.path;
    if (pickedPath == null || pickedPath.trim().isEmpty || !mounted) return;
    final path = capability.normalizeCredentialImportPath(
      kind: ProviderCredentialActionKind.importDirectory,
      path: p.normalize(pickedPath.trim()),
    );
    final cubit = context.read<AppProviderCubit>();
    final actionResult = await cubit.runProviderCredentialAction(
      provider: provider,
      kind: ProviderCredentialActionKind.importDirectory,
      pickedPath: path,
      replace: true,
      persistProvider: widget.persistProvider,
    );
    if (!mounted) return;
    _showResult(actionResult, ProviderCredentialActionKind.importDirectory);
  }

  Future<void> _confirmRevoke(AppProviderConfig provider) async {
    final l10n = context.l10n;
    final capability = _capability(context);
    if (capability == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => TpDialog(
        maxWidth: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TpDialogHeader(
              title: _actionLabel(
                context,
                provider,
                ProviderCredentialActionKind.revoke,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              providerCredentialRevokeConfirmMessage(
                l10n,
                provider,
                messageKey: capability.credentialRevokeConfirmMessageKey,
              ),
            ),
            TpDialogActions(
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: Text(l10n.cancel),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: Text(l10n.delete.delete),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    final cubit = context.read<AppProviderCubit>();
    final actionResult = await cubit.runProviderCredentialAction(
      provider: provider,
      kind: ProviderCredentialActionKind.revoke,
      persistProvider: widget.persistProvider,
    );
    if (!mounted) return;
    _showResult(actionResult, ProviderCredentialActionKind.revoke);
  }

  void _showResult(
    CredentialActionResult result,
    ProviderCredentialActionKind kind,
  ) {
    final l10n = context.l10n;
    final capability = _capability(context);
    final registry = AgentCatalogScope.of(context);
    AppToast.show(
      context,
      message: result.ok
          ? providerCredentialSuccessMessage(
              l10n,
              widget.provider.cli,
              registry: registry,
              style:
                  capability?.credentialSuccessStyle ??
                  ProviderCredentialSuccessStyle.updated,
            )
          : providerCredentialFailureMessage(
              l10n,
              widget.provider.cli,
              result,
              registry: registry,
              style:
                  capability?.credentialFailureStyle ??
                  ProviderCredentialFailureStyle.updateFailed,
            ),
      variant: result.ok ? TpToastVariant.success : TpToastVariant.error,
    );
    widget.onActionCompleted?.call(result, kind);
  }
}

class ProviderCredentialStatusBadge extends StatelessWidget {
  const ProviderCredentialStatusBadge({
    required this.cli,
    required this.ready,
    super.key,
  });

  final AgentId cli;
  final bool ready;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final label = ready
        ? _authenticatedLabel(l10n)
        : _unauthenticatedLabel(l10n);
    final bg = ready ? cs.primaryContainer : cs.errorContainer;
    final fg = ready ? cs.onPrimaryContainer : cs.onErrorContainer;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text(
          label,
          style: TpTextStyles.of(context).xsSemiboldSnugColored(fg),
        ),
      ),
    );
  }
}

String _authenticatedLabel(AppLocalizations l10n) {
  return l10n.provider.credentialsAuthenticated;
}

String _unauthenticatedLabel(AppLocalizations l10n) {
  return l10n.provider.credentialsUnauthenticated;
}

bool _replaceExistingCredentials(ProviderCredentialActionKind kind) {
  return switch (kind) {
    ProviderCredentialActionKind.importGlobal ||
    ProviderCredentialActionKind.importFile ||
    ProviderCredentialActionKind.importDirectory => true,
    _ => false,
  };
}
