import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../cubits/config_cubit.dart';
import '../../cubits/session_preferences_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../pages/config/config_workspace.dart';
import '../../services/app/platform_utils.dart';
import '../../services/cli/cli_display_name.dart';
import '../../services/provider/provider_cli_availability.dart';
import '../cli/agent_catalog_scope.dart';
import '../cli/cli_brand_icon.dart';

/// Replaces [child] with an install CTA when the selected CLI is missing on
/// the active home plane.
class ProviderCliInstallGate extends StatefulWidget {
  const ProviderCliInstallGate({
    required this.cli,
    required this.child,
    this.gateWhen = true,
    this.resolver,
    this.openSettings,
    super.key,
  });

  final AgentId cli;
  final Widget child;
  final bool gateWhen;
  final ProviderCliAvailabilityResolver? resolver;
  final Future<void> Function(BuildContext context)? openSettings;

  @override
  State<ProviderCliInstallGate> createState() => _ProviderCliInstallGateState();
}

class _ProviderCliInstallGateState extends State<ProviderCliInstallGate> {
  ProviderCliAvailabilityResolver? _resolver;
  ProviderCliAvailabilityState _state = ProviderCliAvailabilityState.unknown;
  var _generation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolver ??=
        widget.resolver ?? ProviderCliAvailabilityResolver.fromContext(context);
    _scheduleResolve();
  }

  @override
  void didUpdateWidget(covariant ProviderCliInstallGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cli != widget.cli ||
        oldWidget.gateWhen != widget.gateWhen ||
        oldWidget.resolver != widget.resolver) {
      _resolver =
          widget.resolver ?? ProviderCliAvailabilityResolver.fromContext(context);
      _scheduleResolve();
    }
  }

  void _scheduleResolve() {
    if (!widget.gateWhen) return;
    final generation = ++_generation;
    unawaited(_resolve(generation));
  }

  Future<void> _resolve(int generation) async {
    final resolver = _resolver;
    if (resolver == null) return;
    final next = await resolver.resolve(widget.cli);
    if (!mounted || generation != _generation) return;
    if (next != _state) setState(() => _state = next);
  }

  Future<void> _openSettings() async {
    final override = widget.openSettings;
    if (override != null) {
      await override(context);
    } else if (useAndroidHubNavigation(context)) {
      context.read<ConfigCubit>().selectSection(ConfigSection.cli);
      await context.push('/config/${ConfigSection.cli.routeSegment}');
    } else {
      await showWorkspaceSettingsDialog(
        context,
        initialSection: ConfigSection.cli,
      );
    }
    if (mounted) _scheduleResolve();
  }

  @override
  Widget build(BuildContext context) {
    final gated =
        widget.gateWhen && _state == ProviderCliAvailabilityState.missing;
    final content = gated ? _buildGate(context) : widget.child;
    if (widget.resolver != null) return content;
    return BlocListener<SessionPreferencesCubit, SessionPreferencesState>(
      listenWhen: (previous, current) => previous != current,
      listener: (_, _) => _scheduleResolve(),
      child: content,
    );
  }

  Widget _buildGate(BuildContext context) {
    final l10n = context.l10n;
    final registry = AgentCatalogScope.of(context);
    final name = cliDisplayName(widget.cli, l10n, registry: registry);
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    return Center(
      key: const Key('provider-cli-install-gate'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CliBrandIcon(
              cli: widget.cli,
              label: name,
              size: 48,
              borderRadius: 12,
            ),
            const SizedBox(height: 16),
            Text(
              l10n.appProvider.cliMissingTitle(cli: name),
              textAlign: TextAlign.center,
              style: styles.mdSemiboldTightSnug,
            ),
            const SizedBox(height: 8),
            Text(
              l10n.appProvider.cliMissingHint(cli: name),
              textAlign: TextAlign.center,
              style: styles.smColored(cs.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            FilledButton(
              key: const Key('provider-cli-install-action'),
              onPressed: _openSettings,
              child: Text(l10n.appProvider.cliInstallAction(cli: name)),
            ),
          ],
        ),
      ),
    );
  }
}
