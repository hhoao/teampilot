import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/app_localizations.dart';

void main() {
  test(
    'adapter failure copy is agent-specific and generic copy is neutral',
    () {
      final en = AppLocalizationsEn();
      final zh = AppLocalizationsZh();
      expect(en.acp.launchFailedAntigravityAdapter, contains('Antigravity'));
      expect(zh.acp.launchFailedAntigravityAdapter, contains('Antigravity'));
      expect(en.acp.launchFailedGenericAdapter, isNot(contains('Claude')));
      expect(zh.acp.launchFailedGenericAdapter, isNot(contains('Claude')));
    },
  );
}
