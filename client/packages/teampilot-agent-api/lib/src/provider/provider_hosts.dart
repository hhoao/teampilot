import 'package:flutter/widgets.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../capabilities/headless_capability.dart';
import '../capabilities/provider_capability.dart';
import 'credential_action_types.dart';
import '../models/app_provider_config.dart';
import '../session_home/session_home_context.dart';

/// Host-only session-home materialization for one CLI.
///
/// Agent packages own the [ProviderCapability] metadata and delegate the
/// host-dependent provisioning here.
abstract interface class ProviderSessionHomeHost {
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  );
}

/// Host-only login UI for a provider.
abstract interface class ProviderLoginHost {
  Widget buildLoginDialog(
    BuildContext context, {
    required AppProviderConfig provider,
    required String executable,
  });
}

/// Host-only credential actions/probes/execution.
abstract interface class ProviderCredentialHost {
  List<ProviderCredentialActionSpec> actionsFor(AppProviderConfig provider);
  Future<CredentialProbe> probe(AppProviderConfig provider);
  Future<CredentialActionResult> execute({
    required String providerId,
    required ProviderCredentialActionKind kind,
    ProviderCredentialActionInput input = const ProviderCredentialActionInput(),
  });
}

/// Host-only one-shot provisioning for a CLI.
abstract interface class HeadlessProvisionHost {
  Future<HeadlessProvisionResult> provision(HeadlessProvisionContext ctx);
}
