import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../cubits/session_preferences_cubit.dart';
import '../../widgets/cli/agent_catalog_scope.dart';
import '../../widgets/home_storage_scope.dart';
import '../remote/remote_cli_readiness.dart';
import '../storage/runtime_context.dart';

/// Whether the selected CLI can be used on the active home plane.
enum ProviderCliAvailabilityState { installed, missing, unknown }

ProviderCliAvailabilityState availabilityFromRemote(RemoteCliReadiness result) {
  return switch (result) {
    RemoteCliReady() => ProviderCliAvailabilityState.installed,
    RemoteCliMissing() => ProviderCliAvailabilityState.missing,
    _ => ProviderCliAvailabilityState.unknown,
  };
}

typedef RemoteCliProbe =
    Future<RemoteCliReadiness> Function(RuntimeTarget target, AgentId cli);

/// Resolves CLI availability on the machine that credential actions actually
/// run on: the home plane (local process, SSH, or Termux).
class ProviderCliAvailabilityResolver {
  ProviderCliAvailabilityResolver({
    required this.mode,
    required this.target,
    required this.preferences,
    required this.hasExecutableCapability,
    this.probeRemote,
  });

  factory ProviderCliAvailabilityResolver.fromContext(BuildContext context) {
    final homeContext = homeStorageOf(context).context;
    final registry = AgentCatalogScope.of(context);
    // Only SSH homes need the readiness service; reading it unconditionally
    // would require every test / standalone surface to provide it.
    final readiness = homeContext.mode == StorageBackendMode.ssh
        ? context.read<RemoteCliReadinessService>()
        : null;
    return ProviderCliAvailabilityResolver(
      mode: homeContext.mode,
      target: homeContext.target,
      preferences: context.read<SessionPreferencesCubit>(),
      hasExecutableCapability: (cli) =>
          registry.capability<CliExecutableCapability>(cli) != null,
      probeRemote: readiness == null
          ? null
          : (target, cli) => readiness.probe(target: target, cli: cli),
    );
  }

  final StorageBackendMode mode;
  final RuntimeTarget target;
  final SessionPreferencesCubit preferences;
  final bool Function(AgentId cli) hasExecutableCapability;
  final RemoteCliProbe? probeRemote;

  Future<ProviderCliAvailabilityState> resolve(AgentId cli) async {
    if (!hasExecutableCapability(cli)) {
      return ProviderCliAvailabilityState.installed;
    }
    switch (mode) {
      case StorageBackendMode.native:
        if (!preferences.localDiscoveryCompleted) {
          return ProviderCliAvailabilityState.unknown;
        }
        return preferences.hasKnownCliExecutable(cli)
            ? ProviderCliAvailabilityState.installed
            : ProviderCliAvailabilityState.missing;
      case StorageBackendMode.wsl:
        return ProviderCliAvailabilityState.unknown;
      case StorageBackendMode.ssh:
        final probe = probeRemote;
        if (probe == null) return ProviderCliAvailabilityState.unknown;
        try {
          return availabilityFromRemote(await probe(target, cli));
        } on Object {
          return ProviderCliAvailabilityState.unknown;
        }
    }
  }
}
