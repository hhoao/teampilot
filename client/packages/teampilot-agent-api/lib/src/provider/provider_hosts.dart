import 'package:flutter/widgets.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../agent_capability.dart';
import '../capabilities/headless_capability.dart';
import '../capabilities/provider_capability.dart';
import 'credential_action_types.dart';
import '../models/app_provider_config.dart';
import '../session_home/session_home_context.dart';
import 'form_types.dart';

/// Renders a member's session-home files for one CLI.
///
/// CLI packages implement this on the provider capability (delegating to a
/// [ProviderSessionHomeHost]); the launch chain resolves it from the registry.
abstract interface class SessionHomeMaterializer implements AgentCapability {
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  );
}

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

/// Host-only provider-form fields (e.g. CLI-specific effort editors).
abstract interface class ProviderFormSectionHost {
  Widget buildExtraSection(
    BuildContext context,
    ProviderFormSectionProps props,
  );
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
