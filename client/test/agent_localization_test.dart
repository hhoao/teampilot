import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/agent_localization.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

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

    expect(en.agentText(qoderCn, 'credentialsLoginTitle'), 'Sign in to Qoder');
    expect(zh.agentText(qoderCn, 'credentialsLoginTitle'), '登录 Qoder');
    expect(
      en.agentText(
        codebuddy,
        'credentialsLoginFailed',
        namedArgs: {#error: 'spawn failed'},
      ),
      contains('spawn failed'),
    );
    expect(
      en.agentText(const AgentId('unknown-agent'), 'message', fallback: 'none'),
      'none',
    );
  });

  test(
    'ACP copy keys are owned by capabilities and resolve in both locales',
    () {
      final catalog = AgentCatalog.instance;
      for (final locale in [AppLocalizationsEn(), AppLocalizationsZh()]) {
        for (final definition in catalog.all) {
          final copy = catalog.capability<AcpCopyStyleCapability>(
            definition.id,
          );
          if (copy == null) continue;
          expect(
            locale.translationText(copy.launchFailedAdapterMessageKey),
            isNot(copy.launchFailedAdapterMessageKey),
            reason: definition.id.value,
          );
          final notLoggedIn = copy.notLoggedInMessageKey;
          if (notLoggedIn != null) {
            expect(
              locale.translationText(notLoggedIn),
              isNot(notLoggedIn),
              reason: definition.id.value,
            );
          }
        }
      }
    },
  );
}
