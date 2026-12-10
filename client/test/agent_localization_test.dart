import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/agent_localization.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/provider_usage/managed_provider_catalog.dart';

void main() {
  setUpAll(AgentCatalog.instance.configureForTestWithNoopPorts);

  test('flat-map resolver handles strings, parameters, and fallbacks', () {
    final en = AppLocalizationsEn();
    final zh = AppLocalizationsZh();

    expect(en.translationText('codex.displayName'), 'Codex');
    expect(
      en.translationText(
        'provider.credentialsRevokeConfirm',
        namedArgs: {#name: 'Team row'},
      ),
      'Sign out and remove saved credentials for Team row?',
    );
    expect(
      zh.translationText(
        'provider.credentialsRevokeConfirm',
        namedArgs: {#name: '团队服务商'},
      ),
      '退出登录并删除 团队服务商 的已保存凭据？',
    );
    expect(en.translationText('missing.key', fallback: 'fallback'), 'fallback');
  });

  test('agent messages resolve through the package-owned engine namespace', () {
    final en = AppLocalizationsEn();
    final zh = AppLocalizationsZh();
    const qoderCn = AgentId('qoder-cn');
    const codebuddy = AgentId('codebuddy');
    const grok = AgentId('grok');

    expect(
      en.agentText(
        codebuddy,
        'credentialsSendLogin',
        catalog: AgentCatalog.instance,
      ),
      'Send /login',
    );
    expect(
      zh.agentText(
        codebuddy,
        'credentialsSendLogin',
        catalog: AgentCatalog.instance,
      ),
      '发送 /login',
    );
    expect(
      en.agentText(
        qoderCn,
        'credentialsLoginIntro',
        catalog: AgentCatalog.instance,
      ),
      isNot('credentialsLoginIntro'),
    );
    expect(
      en.agentText(
        grok,
        'credentialsLoginIntro',
        catalog: AgentCatalog.instance,
      ),
      contains('terminal'),
    );
    expect(
      en.agentText(
        const AgentId('unknown-agent'),
        'message',
        fallback: 'none',
        catalog: AgentCatalog.instance,
      ),
      'none',
    );
  });

  test('shared feature copy resolves without agent namespaces', () {
    final en = AppLocalizationsEn();
    final zh = AppLocalizationsZh();

    expect(en.credentialLogin.title(cliName: 'Qoder'), 'Sign in to Qoder');
    expect(zh.credentialLogin.title(cliName: 'Qoder'), '登录 Qoder');
    expect(
      en.credentialLogin.starting(cliName: 'Qoder CLI'),
      'Starting Qoder CLI…',
    );
    expect(
      zh.credentialLogin.exited(cliName: 'Qoder CLI'),
      'Qoder CLI 已退出。请关闭此对话框后重新登录。',
    );
    expect(
      en.credentialLogin.failed(error: 'spawn failed'),
      contains('spawn failed'),
    );
    expect(en.provider.contextWindow, 'Context window (tokens)');
    expect(
      en.sessionUsage.accountUsageSession(cliName: 'Cursor'),
      'Cursor accounts',
    );
    expect(zh.sessionUsage.accountUsageSession(cliName: 'Cursor'), 'Cursor 账号');
    expect(
      en.provider.credentialBindingLinked(credentialDirectory: '.claude'),
      'Follow global (~/.claude)',
    );
    expect(
      en.provider.credentialBindingIsolatedHint(cliName: 'Claude Code'),
      contains('global Claude Code'),
    );
    expect(
      en.provider.credentialsSignInFailed(agentName: 'CodeBuddy'),
      'CodeBuddy sign-in failed.',
    );
  });

  test('feature copy resolves from package-owned keys', () {
    final en = AppLocalizationsEn();
    final zh = AppLocalizationsZh();

    expect(
      en.translationText('claude.memberPresetAgentTypeHint'),
      'e.g. Explore, Plan, or a custom type',
    );
    expect(
      zh.translationText('flashskyai.memberPresetSubtitle'),
      contains('--agent'),
    );
    expect(
      en.translationText(
        'claude.rootSandboxEnvConfirmBody',
        namedArgs: {#host: 'devbox'},
      ),
      contains('Claude as root on devbox'),
    );
    final catalog = ManagedProviderCatalog(registry: AgentCatalog.instance);
    expect(
      en.managedProviderPresetLabel(catalog.presetById('claude-code')),
      'Claude Code',
    );
    expect(
      en.managedProviderPresetLabel(catalog.presetById('qoder-cn')),
      'Qoder CN',
    );
    expect(
      en.managedProviderPresetHint(catalog.presetById('grok-x')),
      contains('Cursor sign-in'),
    );
  });

  test('ACP copy parameters resolve shared messages in both locales', () {
    final catalog = AgentCatalog.instance;
    for (final locale in [AppLocalizationsEn(), AppLocalizationsZh()]) {
      for (final definition in catalog.all) {
        final copy = catalog.capability<AcpCopyStyleCapability>(definition.id);
        if (copy == null) continue;
        final cliName = locale.agentText(
          definition.id,
          'displayName',
          catalog: catalog,
        );
        final adapterName = catalog
            .capability<AcpSettingsCapability>(definition.id)
            ?.adapterExecutableName;
        expect(adapterName, isNotNull, reason: definition.id.value);
        final adapterMessage = locale.translationText(
          'acp.launchFailedAdapter',
          namedArgs: {#cliName: cliName, #adapterName: adapterName},
        );
        expect(adapterMessage, contains(cliName));
        expect(adapterMessage, contains(adapterName!));
        final loginMethodName = copy.loginMethodName;
        if (loginMethodName != null) {
          final loginMessage = locale.translationText(
            'acp.chatNotLoggedInWithLogin',
            namedArgs: {#cliName: cliName, #loginName: loginMethodName},
          );
          expect(loginMessage, contains(cliName));
          expect(loginMessage, contains(loginMethodName));
        }
      }
    }
  });
}
