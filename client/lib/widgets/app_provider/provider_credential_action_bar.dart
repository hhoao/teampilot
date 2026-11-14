import 'dart:async';

import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/models/agent_identity.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:path/path.dart' as p;
import 'package:shared_ui/shared_ui.dart';
import '../app_toast/app_toast.dart';

import '../../cubits/app_provider_cubit.dart';
import '../../cubits/session_preferences_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/app_provider_config.dart';
import '../../models/credential_action_result.dart';
import '../../services/cli/registry/capabilities/cli_executable_capability.dart';
import '../../services/cli/registry/capabilities/interactive_login_capability.dart';
import '../../services/cli/registry/capabilities/provider_capability.dart';
import '../../services/cli/registry/cli_tool_registry_scope.dart';
import '../home_storage_scope.dart';
import '../../utils/debounce/debounce.dart';
import 'provider_credential_messages.dart';
import 'provider_credential_device_code_dialog.dart';

/// Registry-driven login / import actions for official account providers.
class ProviderCredentialActionBar extends StatefulWidget {
  const ProviderCredentialActionBar({
    required this.provider,
    this.ensureSaved,
    super.key,
  });

  final AppProviderConfig provider;

  /// Persists the provider row before credential IO (required on add form).
  final Future<AppProviderConfig?> Function()? ensureSaved;

  @override
  State<ProviderCredentialActionBar> createState() =>
      _ProviderCredentialActionBarState();
}

class _ProviderCredentialActionBarState
    extends State<ProviderCredentialActionBar> {
  var _running = false;
  var _deviceDialogOpen = false;

  ProviderCapability? _capability(BuildContext context) {
    return CliToolRegistryScope.of(
      context,
    ).capability<ProviderCapability>(legacyCliOf(widget.provider.cli));
  }

  @override
  Widget build(BuildContext context) {
    final capability = _capability(context);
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
          _sectionTitle(l10n, legacyCliOf(widget.provider.cli)),
          style: TpTextStyles.of(context).mdSemiboldTightSnug,
        ),
        const SizedBox(width: 8),
        ProviderCredentialStatusBadge(cli: legacyCliOf(widget.provider.cli), ready: ready),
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
    final label = _actionLabel(context.l10n, legacyCliOf(widget.provider.cli), spec.kind);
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
      );
      if (!mounted) return;
      _showResult(actionResult);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  /// Shows the CLI's own login terminal (no non-interactive login command).
  Future<bool?> _runInteractiveLogin(
    InteractiveCliLoginCapability capability,
    AppProviderConfig provider,
  ) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => capability.buildLoginDialog(
        context,
        provider: provider,
        executable: _loginExecutable(capability),
      ),
    );
  }

  /// Configured executable path wins over the bare CLI name.
  String _loginExecutable(InteractiveCliLoginCapability capability) {
    final executable = CliToolRegistryScope.of(
      context,
    ).capability<CliExecutableCapability>(legacyCliOf(widget.provider.cli));
    final key = executable?.preferencesPathKey ?? widget.provider.cli.value;
    try {
      final stored =
          context
              .read<SessionPreferencesCubit>()
              .state
              .preferences
              .cliExecutablePaths[key]
              ?.trim() ??
          '';
      if (stored.isNotEmpty) return stored;
    } on ProviderNotFoundException {
      // Preferences are not in scope (tests / standalone form) — PATH lookup.
    }
    return capability.loginExecutableName;
  }

  Future<void> _importFile(AppProviderConfig provider) async {
    final l10n = context.l10n;
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['json'],
      dialogTitle: _actionLabel(
        l10n,
        legacyCliOf(provider.cli),
        ProviderCredentialActionKind.importFile,
      ),
    );
    final path = result?.files.single.path;
    if (path == null || path.trim().isEmpty || !mounted) return;
    final cubit = context.read<AppProviderCubit>();
    final actionResult = await cubit.runProviderCredentialAction(
      provider: provider,
      kind: ProviderCredentialActionKind.importFile,
      pickedPath: path,
      replace: true,
    );
    if (!mounted) return;
    _showResult(actionResult);
  }

  Future<void> _importDirectory(AppProviderConfig provider) async {
    final l10n = context.l10n;
    final directory = await FilePicker.platform.getDirectoryPath(
      dialogTitle: _actionLabel(
        l10n,
        legacyCliOf(provider.cli),
        ProviderCredentialActionKind.importDirectory,
      ),
    );
    if (directory != null && directory.trim().isNotEmpty) {
      final normalized = p.normalize(directory.trim());
      final path = _resolveCursorImportPath(normalized);
      if (path == null || !mounted) return;
      final cubit = context.read<AppProviderCubit>();
      final actionResult = await cubit.runProviderCredentialAction(
        provider: provider,
        kind: ProviderCredentialActionKind.importDirectory,
        pickedPath: path,
        replace: true,
      );
      if (!mounted) return;
      _showResult(actionResult);
      return;
    }

    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['json'],
      dialogTitle: _actionLabel(
        l10n,
        legacyCliOf(provider.cli),
        ProviderCredentialActionKind.importDirectory,
      ),
    );
    final path = result?.files.single.path;
    if (path == null || path.trim().isEmpty || !mounted) return;
    final resolved = _resolveCursorImportPath(p.normalize(path.trim()));
    if (resolved == null) return;
    final cubit = context.read<AppProviderCubit>();
    final actionResult = await cubit.runProviderCredentialAction(
      provider: provider,
      kind: ProviderCredentialActionKind.importDirectory,
      pickedPath: resolved,
      replace: true,
    );
    if (!mounted) return;
    _showResult(actionResult);
  }

  String? _resolveCursorImportPath(String normalized) {
    if (widget.provider.cli != AgentId('cursor')) return normalized;
    if (_isConfigCursorDir(normalized) || _isWindowsCursorAuthDir(normalized)) {
      return p.join(normalized, 'auth.json');
    }
    if (p.basename(normalized) == 'auth.json') return normalized;
    if (p.basename(normalized) == 'cli-config.json') {
      return p.dirname(normalized);
    }
    if (p.basename(normalized) == '.cursor') return normalized;
    final nested = p.join(normalized, '.cursor');
    if (p.basename(nested) == '.cursor') return nested;
    return normalized;
  }

  bool _isConfigCursorDir(String normalized) {
    if (p.basename(normalized) != 'cursor') return false;
    return p.basename(p.dirname(normalized)) == '.config';
  }

  bool _isWindowsCursorAuthDir(String normalized) {
    if (p.basename(normalized) != 'Cursor') return false;
    return p.basename(p.dirname(normalized)) == 'Roaming';
  }

  Future<void> _confirmRevoke(AppProviderConfig provider) async {
    final l10n = context.l10n;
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
                l10n,
                legacyCliOf(provider.cli),
                ProviderCredentialActionKind.revoke,
              ),
            ),
            const SizedBox(height: 16),
            Text(_revokeConfirmMessage(l10n, provider)),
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
    );
    if (!mounted) return;
    _showResult(actionResult);
  }

  void _showResult(CredentialActionResult result) {
    final l10n = context.l10n;
    AppToast.show(
      context,
      message: result.ok
          ? providerCredentialSuccessMessage(l10n, legacyCliOf(widget.provider.cli))
          : providerCredentialFailureMessage(l10n, legacyCliOf(widget.provider.cli), result),
      variant: result.ok ? TpToastVariant.success : TpToastVariant.error,
    );
  }
}

class ProviderCredentialStatusBadge extends StatelessWidget {
  const ProviderCredentialStatusBadge({
    required this.cli,
    required this.ready,
    super.key,
  });

  final CliTool cli;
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

String _sectionTitle(AppLocalizations l10n, CliTool cli) {
  return switch (cli) {
    CliTool.claude => l10n.claude.officialCredentialsTitle,
    CliTool.cursor => l10n.appProvider.toolCursor,
    CliTool.codex => l10n.appProvider.toolCodex,
    CliTool.opencode => l10n.appProvider.toolOpencode,
    CliTool.flashskyai => l10n.appProvider.toolFlashskyai,
    CliTool.gemini => l10n.appProvider.toolGemini,
    CliTool.codebuddy => l10n.appProvider.toolCodebuddy,
    CliTool.antigravity => l10n.appProvider.toolAntigravity,
    CliTool.qoder => l10n.appProvider.toolQoder,
    CliTool.qoderCn => l10n.appProvider.toolQoderCn,
    CliTool.grok => l10n.appProvider.toolGrok,
  };
}

String _actionLabel(
  AppLocalizations l10n,
  CliTool cli,
  ProviderCredentialActionKind kind,
) {
  return switch (kind) {
    ProviderCredentialActionKind.login => switch (cli) {
      CliTool.claude => l10n.claude.officialCredentialsLogin,
      CliTool.cursor => l10n.cursor.credentialsLogin,
      CliTool.codex => l10n.codex.credentialsLogin,
      CliTool.opencode => l10n.opencode.credentialsLogin,
      CliTool.flashskyai => l10n.appProvider.toolFlashskyai,
      CliTool.gemini => l10n.appProvider.toolGemini,
      CliTool.codebuddy => l10n.codebuddy.credentialsLogin,
      CliTool.antigravity => l10n.antigravity.credentialsLogin,
      CliTool.qoder => l10n.qoder.credentialsLogin,
      CliTool.qoderCn => l10n.qoder.credentialsLogin,
      CliTool.grok => l10n.grok.credentialsLogin,
    },
    ProviderCredentialActionKind.importGlobal => switch (cli) {
      CliTool.claude => l10n.claude.officialCredentialsImportGlobal,
      CliTool.cursor => l10n.cursor.credentialsImportGlobal,
      CliTool.codex => l10n.codex.credentialsImportGlobal,
      CliTool.opencode => l10n.opencode.credentialsImportGlobal,
      CliTool.flashskyai => l10n.appProvider.toolFlashskyai,
      CliTool.gemini => l10n.appProvider.toolGemini,
      CliTool.codebuddy => l10n.appProvider.toolCodebuddy,
      CliTool.antigravity => l10n.appProvider.toolAntigravity,
      CliTool.qoder => l10n.appProvider.toolQoder,
      CliTool.qoderCn => l10n.appProvider.toolQoderCn,
      CliTool.grok => l10n.grok.credentialsImportGlobal,
    },
    ProviderCredentialActionKind.importFile => switch (cli) {
      CliTool.claude => l10n.claude.officialCredentialsImportFile,
      CliTool.cursor => l10n.cursor.credentialsImportFile,
      CliTool.codex => l10n.codex.credentialsImportFile,
      CliTool.opencode => l10n.opencode.credentialsImportFile,
      CliTool.flashskyai => l10n.appProvider.toolFlashskyai,
      CliTool.gemini => l10n.appProvider.toolGemini,
      CliTool.codebuddy => l10n.appProvider.toolCodebuddy,
      CliTool.antigravity => l10n.appProvider.toolAntigravity,
      CliTool.qoder => l10n.appProvider.toolQoder,
      CliTool.qoderCn => l10n.appProvider.toolQoderCn,
      CliTool.grok => l10n.grok.credentialsImportGlobal,
    },
    ProviderCredentialActionKind.importDirectory =>
      l10n.cursor.credentialsImportFile,
    ProviderCredentialActionKind.revoke => switch (cli) {
      CliTool.claude => l10n.claude.officialCredentialsRevoke,
      CliTool.cursor => l10n.cursor.credentialsRevoke,
      CliTool.codex => l10n.codex.credentialsRevoke,
      CliTool.opencode => l10n.opencode.credentialsRevoke,
      CliTool.flashskyai => l10n.appProvider.toolFlashskyai,
      CliTool.gemini => l10n.appProvider.toolGemini,
      CliTool.codebuddy => l10n.appProvider.toolCodebuddy,
      CliTool.antigravity => l10n.appProvider.toolAntigravity,
      CliTool.qoder => l10n.appProvider.toolQoder,
      CliTool.qoderCn => l10n.appProvider.toolQoderCn,
      CliTool.grok => l10n.appProvider.toolGrok,
    },
  };
}

String _authenticatedLabel(AppLocalizations l10n) {
  return l10n.provider.credentialsAuthenticated;
}

String _unauthenticatedLabel(AppLocalizations l10n) {
  return l10n.provider.credentialsUnauthenticated;
}

String _revokeConfirmMessage(
  AppLocalizations l10n,
  AppProviderConfig provider,
) {
  return switch (provider.cli.value) {
    'claude' => l10n.claude.officialCredentialsRevokeConfirm(
      name: provider.name,
    ),
    'cursor' => l10n.cursor.credentialsRevokeConfirm(name: provider.name),
    'codex' => l10n.codex.credentialsRevokeConfirm(name: provider.name),
    'opencode' => l10n.opencode.credentialsRevokeConfirm(name: provider.name),
    'flashskyai' => l10n.appProvider.toolFlashskyai,
    'gemini' => l10n.appProvider.toolGemini,
    'codebuddy' => l10n.appProvider.toolCodebuddy,
    'antigravity' => l10n.appProvider.toolAntigravity,
    'qoder' => l10n.appProvider.toolQoder,
    'qoder-cn' => l10n.appProvider.toolQoderCn,
    'grok' => l10n.appProvider.toolGrok,
    // Unknown identity (cannot happen with the registered agents today):
    // fall back to the generic confirmation instead of mislabelling the CLI.
    _ => l10n.claude.officialCredentialsRevokeConfirm(name: provider.name),
  };
}

bool _replaceExistingCredentials(ProviderCredentialActionKind kind) {
  return switch (kind) {
    ProviderCredentialActionKind.importGlobal ||
    ProviderCredentialActionKind.importFile ||
    ProviderCredentialActionKind.importDirectory => true,
    _ => false,
  };
}
