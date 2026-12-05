
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/agent_localization.dart';

void main() {
  test('adapter failure copy is parameterized and generic copy is neutral', () {
    final en = AppLocalizationsEn();
    final zh = AppLocalizationsZh();
    expect(
      en.translationText(
        'acp.launchFailedAdapter',
        namedArgs: {#cliName: 'Antigravity', #adapterName: 'test-adapter'},
      ),
      contains('Antigravity ACP adapter (test-adapter)'),
    );
    expect(
      zh.translationText(
        'acp.launchFailedAdapter',
        namedArgs: {#cliName: 'Antigravity', #adapterName: 'test-adapter'},
      ),
      contains('Antigravity ACP 适配器（test-adapter）'),
    );
    expect(
      en.translationText('acp.launchFailedGenericAdapter'),
      isNot(contains('Claude')),
    );
    expect(
      zh.translationText('acp.launchFailedGenericAdapter'),
      isNot(contains('Claude')),
    );
  });
}
