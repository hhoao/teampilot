import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/l10n_extensions.dart';
import 'package:teampilot/models/credential_action_result.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/widgets/app_provider/provider_credential_messages.dart';
import 'package:teampilot_common/agent_id.dart';

/// The credential message functions key off [AgentId.value] strings rather
/// than an exhaustive [CliTool] switch, so the compiler can no longer prove
/// every registered identity has a message. This gate keeps that guarantee:
/// each identity must resolve to a real message (not the `_ => cli.value`
/// wildcard), and an unknown identity must actually hit the wildcard — the
/// divergent sentinel proves the gate would notice a missing case.
void main() {
  final l10n = AppLocalizationsEn();
  final identities = [for (final cli in CliTool.values) AgentId(cli.value)];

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
  });
}
