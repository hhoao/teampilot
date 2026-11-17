import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/l10n_extensions.dart';
import 'package:teampilot/models/app_provider_config.dart';
import 'package:teampilot/models/credential_action_result.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot/services/cli/registry/capabilities/provider_capability.dart';
import 'package:teampilot/widgets/app_provider/provider_credential_action_bar.dart';
import 'package:teampilot/widgets/app_provider/provider_credential_messages.dart';
import 'package:teampilot_common/agent_id.dart';

/// The credential message functions key off [AgentId.value] strings rather
/// than an exhaustive [AgentIdentityRef] switch, so the compiler can no longer prove
/// every registered identity has a message. This gate keeps that guarantee:
/// each identity must resolve to a real message (not the `_ => cli.value`
/// wildcard), and an unknown identity must actually hit the wildcard — the
/// divergent sentinel proves the gate would notice a missing case.
void main() {
  final l10n = AppLocalizationsEn();
  // The generated identity list is the authority (Spec 10.27). Using it here
  // means a newly generated agent without message cases fails this gate.
  final identities = AppAgentRegistry.instance.builtInIds;

  test('every registered identity resolves a success message', () {
    for (final id in identities) {
      expect(
        providerCredentialSuccessMessage(l10n, id),
        isNot(id.value),
        reason: '${id.value} fell through to the wildcard',
      );
    }
  });

  test('every registered identity resolves a generic failure message', () {
    // `success` has failure == null, so this exercises _genericFailureMessage.
    for (final id in identities) {
      expect(
        providerCredentialFailureMessage(
          l10n,
          id,
          CredentialActionResult.success,
        ),
        isNot(id.value),
        reason: '${id.value} fell through to the wildcard',
      );
    }
  });

  test('every registered identity resolves a provider tool label', () {
    for (final id in identities) {
      expect(
        l10n.appProviderToolLabel(id),
        isNot(id.value),
        reason: '${id.value} fell through to the wildcard',
      );
    }
  });

  test('every registered identity resolves a credential section title', () {
    for (final id in identities) {
      expect(
        providerCredentialSectionTitle(l10n, id),
        isNot(id.value),
        reason: '${id.value} fell through to the wildcard',
      );
    }
  });

  test('every registered identity resolves an action label for every kind', () {
    for (final kind in ProviderCredentialActionKind.values) {
      for (final id in identities) {
        expect(
          providerCredentialActionLabel(l10n, id, kind),
          isNot(id.value),
          reason: '${id.value}/${kind.name} fell through to the wildcard',
        );
      }
    }
  });

  test('every registered identity resolves a revoke confirmation', () {
    for (final id in identities) {
      final provider = AppProviderConfig(id: 'row', cli: id, name: 'Row');
      // The revoke wildcard is a generic (name-parameterised) confirmation,
      // not cli.value, so only non-emptiness is assertable here.
      expect(
        providerCredentialRevokeConfirmMessage(l10n, provider),
        isNotEmpty,
        reason: id.value,
      );
    }
  });

  test('wildcard is observable so a missing case fails the gate', () {
    const unknown = AgentId('sentinel-cli');
    expect(providerCredentialSuccessMessage(l10n, unknown), unknown.value);
    expect(
      providerCredentialFailureMessage(
        l10n,
        unknown,
        CredentialActionResult.success,
      ),
      unknown.value,
    );
    expect(providerCredentialSectionTitle(l10n, unknown), unknown.value);
    expect(l10n.appProviderToolLabel(unknown), unknown.value);
    for (final kind in ProviderCredentialActionKind.values) {
      // importDirectory has no per-CLI switch; it always returns a fixed label.
      if (kind == ProviderCredentialActionKind.importDirectory) continue;
      expect(
        providerCredentialActionLabel(l10n, unknown, kind),
        unknown.value,
        reason: kind.name,
      );
    }
  });
}
