import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/l10n_extensions.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/services/cli/cli_display_name.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/app_provider/provider_credential_messages.dart';

void main() {
  final l10n = AppLocalizationsEn();
  final catalog = AgentCatalog.instance;

  setUpAll(catalog.configureForTestWithNoopPorts);

  AppProviderConfig officialProvider(AgentId id) => AppProviderConfig(
    id: 'row',
    cli: id,
    name: 'Row',
    category: AppProviderCategory.official,
    isOfficial: true,
  );

  test('every registered identity resolves a provider tool label', () {
    for (final id in catalog.builtInIds) {
      expect(
        cliDisplayName(id, l10n),
        isNot(id.value),
        reason: '${id.value} fell through to the wildcard',
      );
    }
  });

  test('credential actions declare resolvable localization keys', () {
    for (final id in catalog.builtInIds) {
      final capability = catalog.capability<ProviderCapability>(id);
      expect(capability, isNotNull, reason: id.value);
      final provider = officialProvider(id);
      for (final spec in capability!.actionsFor(provider)) {
        expect(
          l10n.providerCredentialText(spec.labelKey),
          isNot(spec.labelKey),
          reason: '${id.value}/${spec.kind.name} has no localization',
        );
      }
    }
  });

  test('credential result keys resolve for every applicable identity', () {
    final locales = [l10n, AppLocalizationsZh()];
    for (final id in catalog.builtInIds) {
      final capability = catalog.capability<ProviderCapability>(id)!;
      final provider = officialProvider(id);
      if (!capability.appliesTo(provider)) continue;

      final sectionKey = capability.credentialSectionTitleKey;
      final successKey = capability.credentialSuccessMessageKey;
      final failureKey = capability.credentialFailureMessageKey;
      expect(successKey, isNotNull, reason: id.value);
      expect(failureKey, isNotNull, reason: id.value);
      for (final locale in locales) {
        final section = sectionKey == null
            ? cliDisplayName(id, locale)
            : locale.providerCredentialText(sectionKey);
        expect(section, isNot(id.value), reason: id.value);
        if (sectionKey != null) {
          expect(section, isNot(sectionKey), reason: id.value);
        }
        expect(
          locale.providerCredentialText(successKey!),
          isNot(successKey),
          reason: id.value,
        );
        final failure = providerCredentialFailureMessage(
          locale,
          id,
          CredentialActionResult.success,
          messageKey: failureKey,
        );
        expect(failure, isNot(id.value), reason: id.value);
        expect(failure, isNot(failureKey), reason: id.value);
      }
    }
  });

  test('revoke confirmations resolve from capability keys', () {
    for (final id in catalog.builtInIds) {
      final capability = catalog.capability<ProviderCapability>(id)!;
      final provider = officialProvider(id);
      final hasRevoke = capability
          .actionsFor(provider)
          .any((spec) => spec.kind == ProviderCredentialActionKind.revoke);
      if (!hasRevoke) continue;

      expect(capability.credentialRevokeConfirmMessageKey, isNotNull);
      expect(
        providerCredentialRevokeConfirmMessage(
          l10n,
          provider,
          messageKey: capability.credentialRevokeConfirmMessageKey,
        ),
        contains(provider.name),
      );
    }
  });

  test('cursor owns credential import path normalization', () {
    final capability = catalog.capability<ProviderCapability>(
      const AgentId('cursor'),
    )!;
    expect(
      capability.normalizeCredentialImportPath(
        kind: ProviderCredentialActionKind.importDirectory,
        path: '/home/user/.config/cursor',
      ),
      '/home/user/.config/cursor/auth.json',
    );
    expect(
      capability.normalizeCredentialImportPath(
        kind: ProviderCredentialActionKind.importDirectory,
        path: '/home/user/Downloads',
      ),
      '/home/user/Downloads/.cursor',
    );
  });

  test('unknown identities and keys keep observable fallbacks', () {
    const unknown = AgentId('sentinel-cli');
    expect(cliDisplayName(unknown, l10n), unknown.value);
    expect(providerCredentialSuccessMessage(l10n, unknown), unknown.value);
    expect(
      providerCredentialFailureMessage(
        l10n,
        unknown,
        CredentialActionResult.success,
      ),
      unknown.value,
    );
    expect(l10n.providerCredentialText('unknown.key'), 'unknown.key');
  });
}
