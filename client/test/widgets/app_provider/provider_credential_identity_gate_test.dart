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
        cliDisplayName(id, l10n, registry: AgentCatalog.instance),
        isNot(id.value),
        reason: '${id.value} fell through to the wildcard',
      );
    }
  });

  test('credential actions resolve feature-owned labels', () {
    for (final id in catalog.builtInIds) {
      final capability = catalog.capability<ProviderCapability>(id);
      expect(capability, isNotNull, reason: id.value);
      final provider = officialProvider(id);
      for (final spec in capability!.actionsFor(provider)) {
        final label = providerCredentialActionLabel(l10n, spec);
        expect(label, isNotEmpty, reason: '${id.value}/${spec.kind.name}');
        expect(label, isNot(spec.kind.name), reason: id.value);
      }
    }
  });

  test(
    'credential action labels use feature defaults and package arguments',
    () {
      final expected = <AgentId, Map<ProviderCredentialActionKind, String>>{
        const AgentId('claude'): {
          ProviderCredentialActionKind.login: 'Sign in with Claude',
          ProviderCredentialActionKind.importGlobal: 'Import from ~/.claude',
          ProviderCredentialActionKind.importFile: 'Import file…',
        },
        const AgentId('codex'): {
          ProviderCredentialActionKind.login: 'Sign in with OpenAI',
          ProviderCredentialActionKind.importGlobal: 'Import from ~/.codex',
          ProviderCredentialActionKind.importFile: 'Import auth.json…',
        },
        const AgentId('cursor'): {
          ProviderCredentialActionKind.login: 'Sign in with Cursor',
          ProviderCredentialActionKind.importDirectory: 'Import directory…',
        },
        const AgentId('grok'): {
          ProviderCredentialActionKind.importGlobal: 'Import existing login',
        },
      };

      for (final entry in expected.entries) {
        final specs = catalog
            .capability<ProviderCapability>(entry.key)!
            .actionsFor(officialProvider(entry.key));
        for (final action in entry.value.entries) {
          final spec = specs.firstWhere((spec) => spec.kind == action.key);
          expect(
            providerCredentialActionLabel(l10n, spec),
            action.value,
            reason: '${entry.key.value}/${action.key.name}',
          );
        }
      }
    },
  );

  test('feature maps every credential action kind to localized copy', () {
    const specs = <ProviderCredentialActionKind, ProviderCredentialActionSpec>{
      ProviderCredentialActionKind.login: ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.login,
      ),
      ProviderCredentialActionKind.importGlobal: ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.importGlobal,
      ),
      ProviderCredentialActionKind.importFile: ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.importFile,
      ),
      ProviderCredentialActionKind.importDirectory:
          ProviderCredentialActionSpec(
            kind: ProviderCredentialActionKind.importDirectory,
          ),
      ProviderCredentialActionKind.revoke: ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.revoke,
      ),
    };
    const expectedEn = <ProviderCredentialActionKind, String>{
      ProviderCredentialActionKind.login: 'Sign in',
      ProviderCredentialActionKind.importGlobal: 'Import existing login',
      ProviderCredentialActionKind.importFile: 'Import file…',
      ProviderCredentialActionKind.importDirectory: 'Import directory…',
      ProviderCredentialActionKind.revoke: 'Sign out',
    };
    const expectedZh = <ProviderCredentialActionKind, String>{
      ProviderCredentialActionKind.login: '登录',
      ProviderCredentialActionKind.importGlobal: '导入已有登录',
      ProviderCredentialActionKind.importFile: '导入文件…',
      ProviderCredentialActionKind.importDirectory: '导入目录…',
      ProviderCredentialActionKind.revoke: '退出登录',
    };
    for (final entry in specs.entries) {
      expect(
        providerCredentialActionLabel(l10n, entry.value),
        expectedEn[entry.key],
      );
      expect(
        providerCredentialActionLabel(AppLocalizationsZh(), entry.value),
        expectedZh[entry.key],
      );
    }
  });

  test('agent-specific action labels use an explicit full-key override', () {
    const spec = ProviderCredentialActionSpec(
      kind: ProviderCredentialActionKind.login,
      labelKeyOverride: 'provider.credentialsAuthenticated',
    );
    expect(providerCredentialActionLabel(l10n, spec), 'Authenticated');
  });

  test('named failure styles use feature copy and localized agent names', () {
    final expected = <AgentId, String>{
      const AgentId('grok'): 'The Grok CLI action failed',
      const AgentId('qoder'): 'The Qoder action failed',
    };
    for (final entry in expected.entries) {
      final capability = catalog.capability<ProviderCapability>(entry.key)!;
      expect(
        providerCredentialFailureMessage(
          l10n,
          entry.key,
          CredentialActionResult.success,
          style: capability.credentialFailureStyle,
          registry: AgentCatalog.instance,
        ),
        entry.value,
      );
    }
  });

  test('credential binding labels use capability-owned parameters', () {
    const claude = AgentId('claude');
    final capability = catalog.capability<ProviderCapability>(claude)!;

    expect(
      providerCredentialBindingText(
        l10n,
        claude,
        capability,
        'credentialBindingLinked',
        registry: AgentCatalog.instance,
      ),
      'Follow global (~/.claude)',
    );
    expect(
      providerCredentialBindingHintText(
        l10n,
        claude,
        'credentialBindingIsolatedHint',
        registry: AgentCatalog.instance,
      ),
      contains('global Claude Code'),
    );
  });

  test('credential result styles resolve for every applicable identity', () {
    final locales = [l10n, AppLocalizationsZh()];
    for (final id in catalog.builtInIds) {
      final capability = catalog.capability<ProviderCapability>(id)!;
      final provider = officialProvider(id);
      if (!capability.appliesTo(provider)) continue;

      final sectionKey = capability.credentialSectionTitleKey;
      for (final locale in locales) {
        final section = sectionKey == null
            ? cliDisplayName(id, locale, registry: AgentCatalog.instance)
            : locale.providerCredentialText(sectionKey);
        expect(section, isNotEmpty, reason: id.value);
        if (sectionKey != null) {
          expect(section, isNot(sectionKey), reason: id.value);
        }
        final success = providerCredentialSuccessMessage(
          locale,
          id,
          style: capability.credentialSuccessStyle,
          registry: AgentCatalog.instance,
        );
        final failure = providerCredentialFailureMessage(
          locale,
          id,
          CredentialActionResult.success,
          style: capability.credentialFailureStyle,
          registry: AgentCatalog.instance,
        );
        expect(success, isNotEmpty, reason: id.value);
        expect(failure, isNotEmpty, reason: id.value);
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
    expect(
      cliDisplayName(unknown, l10n, registry: AgentCatalog.instance),
      unknown.value,
    );
    expect(l10n.providerCredentialText('unknown.key'), 'unknown.key');
  });
}
