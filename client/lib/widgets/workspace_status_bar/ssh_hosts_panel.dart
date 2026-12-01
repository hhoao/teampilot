import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/ssh_connection_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../services/ssh/ssh_connection_failure.dart';

/// Display-only view of [SshConnectionState] with the current home host
/// removed. The cubit keeps the home in its maps so `connect` still works;
/// the status bar hides it here without mutating cubit state.
extension SshHostsStatusBarView on SshConnectionState {
  SshConnectionState excluding(String? homeProfileId) {
    if (homeProfileId == null ||
        (!hostsById.containsKey(homeProfileId) &&
            !profileOrder.contains(homeProfileId))) {
      return this;
    }
    return SshConnectionState(
      hostsById: Map<String, SshHostConnectionVm>.of(hostsById)
        ..remove(homeProfileId),
      profileOrder: profileOrder
          .where((id) => id != homeProfileId)
          .toList(growable: false),
    );
  }
}

/// Open Remote Hosts popover body (header, host rows, Manage).
class SshHostsPanel extends StatelessWidget {
  const SshHostsPanel({
    this.onManage,
    this.onOpenTerminal,
    this.homeSshProfileId,
    super.key,
  });

  /// Jump to SSH profile management (caller closes the popover).
  final VoidCallback? onManage;

  /// Open a floating shell for the host's SSH profile (caller closes the
  /// popover).
  final ValueChanged<String>? onOpenTerminal;

  /// Resolves the current home's SSH profile id, hidden from the host rows.
  final String? Function()? homeSshProfileId;

  static const double panelWidth = 320;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SshConnectionCubit, SshConnectionState>(
      builder: (context, state) {
        final l10n = context.l10n;
        final styles = TpTextStyles.of(context);
        final cs = Theme.of(context).colorScheme;
        final cubit = context.read<SshConnectionCubit>();
        final visible = state.excluding(homeSshProfileId?.call());
        final connected = visible.connectedHosts;
        final inactive = visible.inactiveHosts;

        return SizedBox(
          width: panelWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                child: Text(
                  l10n.ssh.hostsPanelTitle,
                  style: styles.xs.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.8,
                    height: 1.0,
                  ),
                ),
              ),
              for (final host in connected)
                _HostRow(
                  host: host,
                  onConnect: () => unawaited(cubit.connect(host.profileId)),
                  onDisconnect: () =>
                      unawaited(cubit.disconnect(host.profileId)),
                  onOpenTerminal: onOpenTerminal == null
                      ? null
                      : () => onOpenTerminal!(host.profileId),
                ),
              for (final host in inactive)
                _HostRow(
                  host: host,
                  onConnect: () => unawaited(cubit.connect(host.profileId)),
                  onDisconnect: () =>
                      unawaited(cubit.disconnect(host.profileId)),
                  onOpenTerminal: onOpenTerminal == null
                      ? null
                      : () => onOpenTerminal!(host.profileId),
                ),
              const TpActionMenuDivider(),
              _ManageRow(onTap: onManage),
            ],
          ),
        );
      },
    );
  }
}

class _HostRow extends StatelessWidget {
  const _HostRow({
    required this.host,
    required this.onConnect,
    required this.onDisconnect,
    this.onOpenTerminal,
  });

  final SshHostConnectionVm host;
  final VoidCallback onConnect;
  final VoidCallback onDisconnect;
  final VoidCallback? onOpenTerminal;

  Color _dotColor(ColorScheme cs) => switch (host.status) {
    SshHostUiStatus.connected => const Color(0xFF10B981),
    SshHostUiStatus.connecting ||
    SshHostUiStatus.reconnecting => Colors.amber.shade500,
    SshHostUiStatus.error || SshHostUiStatus.authFailed => cs.error,
    SshHostUiStatus.disconnected => cs.onSurfaceVariant.withValues(alpha: 0.45),
  };

  String _statusLabel(BuildContext context) {
    final l10n = context.l10n;
    return switch (host.status) {
      SshHostUiStatus.disconnected => l10n.sshProfile.statusDisconnected,
      SshHostUiStatus.connecting => l10n.sshProfile.statusConnecting,
      SshHostUiStatus.reconnecting => l10n.sshProfile.statusReconnecting,
      SshHostUiStatus.connected => l10n.sshProfile.statusConnected,
      SshHostUiStatus.authFailed => l10n.sshProfile.statusAuthFailed,
      SshHostUiStatus.error => l10n.sshProfile.statusError,
    };
  }

  bool get _reconnectable =>
      host.status == SshHostUiStatus.disconnected ||
      host.status == SshHostUiStatus.error ||
      host.status == SshHostUiStatus.authFailed;

  bool get _busy =>
      host.status == SshHostUiStatus.connecting ||
      host.status == SshHostUiStatus.reconnecting;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    final detail = host.errorDetail?.trim();
    final showDetail =
        (host.status == SshHostUiStatus.error ||
            host.status == SshHostUiStatus.authFailed) &&
        detail != null &&
        detail.isNotEmpty;
    final subtitle = showDetail
        ? '${l10n.ssh.hostsRowKind} · ${_statusLabel(context)} · ${sshErrorDetailUserMessage(detail, l10n)}'
        : '${l10n.ssh.hostsRowKind} · ${_statusLabel(context)}';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: _dotColor(cs),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  host.label,
                  style: styles.sm.copyWith(
                    fontWeight: FontWeight.w500,
                    height: 1.2,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: styles.xs.copyWith(
                    color: cs.onSurfaceVariant,
                    height: 1.2,
                  ),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 2,
                ),
              ],
            ),
          ),
          if (!_busy) ...[
            const SizedBox(width: 8),
            if (_reconnectable)
              _ActionChip(label: l10n.sshProfile.connect, onTap: onConnect)
            else if (host.status == SshHostUiStatus.connected)
              _ActionChip(
                label: l10n.sshProfile.disconnect,
                onTap: onDisconnect,
                muted: true,
              ),
          ],
          if (onOpenTerminal != null) ...[
            const SizedBox(width: 4),
            _TerminalButton(
              key: Key('ssh-host-terminal-${host.profileId}'),
              tooltip: l10n.ssh.hostsOpenTerminal,
              onTap: onOpenTerminal!,
            ),
          ],
        ],
      ),
    );
  }
}

class _TerminalButton extends StatelessWidget {
  const _TerminalButton({
    required this.tooltip,
    required this.onTap,
    super.key,
  });

  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hoverFill = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.05);

    return Tooltip(
      message: tooltip,
      child: TpHover(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        hoverColor: hoverFill,
        padding: const EdgeInsets.all(4),
        child: Icon(Icons.terminal, size: 14, color: cs.onSurfaceVariant),
      ),
    );
  }
}

class _ActionChip extends StatelessWidget {
  const _ActionChip({
    required this.label,
    required this.onTap,
    this.muted = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hoverFill = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.05);

    return TpHover(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      hoverColor: hoverFill,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Text(
        label,
        style: styles.xs.copyWith(
          fontWeight: FontWeight.w500,
          color: muted ? cs.onSurfaceVariant : cs.onSurface,
          height: 1.2,
        ),
      ),
    );
  }
}

class _ManageRow extends StatelessWidget {
  const _ManageRow({this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hoverFill = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.05);

    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 0),
      child: TpHover(
        onTap: onTap,
        enabled: onTap != null,
        borderRadius: BorderRadius.circular(6),
        hoverColor: hoverFill,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        height: 34,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            l10n.ssh.hostsManage,
            style: styles.sm.copyWith(color: cs.onSurface, height: 1.2),
          ),
        ),
      ),
    );
  }
}
