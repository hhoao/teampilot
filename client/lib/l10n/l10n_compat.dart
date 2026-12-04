// Hand-written compat layer for slang-based localization.
//
// Provides gen_l10n-style primitives (`LocalizationsDelegate`, static delegate
// lists, `lookupAppLocalizations`) so tests and pre-bootstrap error pages keep
// their existing wiring, while production code uses slang's TranslationProvider.

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
// MaterialLocalizations is a `material_ui` type now that Material widgets come
// from that package. `GlobalMaterialLocalizations.delegates` bundles the
// material_ui, cupertino_ui, and widgets delegates (the same list Flutter's own
// MaterialApp installs), so the deprecated flutter_localizations copies are no
// longer registered.
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;

import 'translations.g.dart';
import 'translations_zh.g.dart' show AppLocalizationsZh;

/// Serves [AppLocalizations] through Flutter's `Localizations` mechanism,
/// mirroring gen_l10n's generated delegate. Used by widget tests and error
/// pages that render before/without `TranslationProvider`.
class AppLocalizationsCompatDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const AppLocalizationsCompatDelegate();

  @override
  bool isSupported(Locale locale) =>
      locale.languageCode == 'en' || locale.languageCode == 'zh';

  @override
  // SynchronousFuture mirrors gen_l10n's generated delegate so `Localizations`
  // builds its subtree within the same frame (tests pump once).
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));

  @override
  bool shouldReload(AppLocalizationsCompatDelegate old) => false;
}

/// gen_l10n-compatible delegate list: our own delegate first, then the
/// framework delegates (Material/Cupertino widgets, text direction).
const appLocalizationsDelegates = <LocalizationsDelegate<dynamic>>[
  AppLocalizationsCompatDelegate(),
  ...GlobalMaterialLocalizations.delegates,
];

/// gen_l10n-compatible supported locales.
const appLocalizationsSupportedLocales = <Locale>[Locale('en'), Locale('zh')];

/// Registers plural resolvers for locales slang ships no built-in rule for.
///
/// slang resolves plural strings per language from its own table, which covers
/// `en` but not `zh`. Without an entry it prints
/// `Resolver for <lang = zh> not specified!` for every plural string and falls
/// back to a zero/one/other heuristic — correct output, but noisy logs. Chinese
/// has a single CLDR plural category (`other`), and `en`'s rule (0→zero,
/// 1→one, else→other) selects exactly the variants our zh strings author, so
/// reuse it.
/// Idempotent; call before the first plural string is resolved.
void ensureSlangPluralResolvers() {
  if (_pluralResolversRegistered) return;
  _pluralResolversRegistered = true;
  LocaleSettings.setPluralResolverSync(
    locale: AppLocale.zh,
    cardinalResolver: PluralResolvers.cardinal('en'),
  );
}

bool _pluralResolversRegistered = false;

/// gen_l10n-compatible lookup function.
///
/// Compat instances are built fresh (not via [LocaleSettings]), so they need
/// the plural resolver passed in explicitly; see [ensureSlangPluralResolvers].
AppLocalizations lookupAppLocalizations(Locale locale) {
  ensureSlangPluralResolvers();
  return locale.languageCode == 'zh'
      ? AppLocalizationsZh(cardinalResolver: PluralResolvers.cardinal('en'))
      : AppLocalizationsEn();
}

/// gen_l10n-compat: `BuildContext.l10n` accessor, also re-exported through
/// `app_localizations.dart` for files that import the shim directly.
extension BuildContextL10n on BuildContext {
  /// Slang-backed translations.
  ///
  /// Resolution order:
  /// 1. Flutter `Localizations` (tests and pre-bootstrap error pages using
  ///    [AppLocalizationsCompatDelegate]).
  /// 2. slang's `TranslationProvider` (production; rebuilds on locale change).
  AppLocalizations get l10n {
    final viaLocalizations = Localizations.of<AppLocalizations>(
      this,
      AppLocalizations,
    );
    if (viaLocalizations != null) return viaLocalizations;
    return AppLocalizations.of(this);
  }
}

/// gen_l10n-compat: language tag of this instance's locale (used e.g. for
/// `DateFormat` locale selection).
extension AppLocalizationsLocaleName on AppLocalizations {
  String get localeName => $meta.locale.languageCode;
}
