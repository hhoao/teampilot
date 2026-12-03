import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/app_localizations.dart';

/// slang ships no built-in plural resolver for `zh`, so every Chinese plural
/// string used to print `Resolver for <lang = zh> not specified!`. Both the
/// compat lookup and [LocaleSettings] must resolve them without logging.
void main() {
  test('zh plural strings resolve without missing-resolver warnings', () {
    final logs = <String>[];
    late String compatText;
    late String settingsText;

    runZoned(
      () {
        ensureSlangPluralResolvers();
        compatText = lookupAppLocalizations(
          const Locale('zh'),
        ).my.teamsMemberCount(count: 3);
        LocaleSettings.setLocaleSync(AppLocale.zh);
        settingsText = LocaleSettings.instance.currentTranslations.my
            .teamsMemberCount(count: 5);
      },
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) => logs.add(line),
      ),
    );

    expect(compatText, '3 名成员');
    expect(settingsText, '5 名成员');
    expect(logs, isEmpty, reason: logs.join('\n'));
  });
}
