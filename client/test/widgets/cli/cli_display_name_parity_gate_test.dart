import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/l10n_extensions.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';

/// There are two independent sources of a CLI's user-visible name:
///
///   * `appProviderToolLabel(id)` — localized, from `appProvider_<lang>.i18n.json`
///     (`toolClaude`, …). Used by provider/config/launch surfaces.
///   * `AppAgentRegistry.metadata(id).displayName` — a hard-coded English string
///     shipped by each agent package. `usageCliLabel` reads this, so the usage
///     page shows it verbatim (not localized).
///
/// When they disagree, the same CLI is named differently on different pages
/// (e.g. config says "Grok CLI", usage says "Grok"). This gate pins the current
/// state so a *new* CLI — or a change to either source — that introduces an
/// unregistered divergence fails the build.
///
/// The four entries in [_knownDivergence] are the existing dual-track gaps
/// (design spec §49.5). Unifying them requires deciding which source is
/// authoritative (a product decision), so they are recorded here rather than
/// silently merged. When a gap is fixed, remove its row — the gate fails if a
/// "known" gap no longer diverges, so this table cannot rot.
void main() {
  setUpAll(() {
    AppAgentRegistry.instance.configureForTestWithNoopPorts();
  });

  /// id -> (enLabel == displayName, zhLabel == displayName).
  const known = <String, (bool, bool)>{
    'flashskyai': (false, false), // agent "FlashSky"  vs l10n "FlashSkyAI"
    'gemini': (false, false), // agent "Gemini"    vs l10n "Gemini CLI"
    'grok': (false, false), // agent "Grok"      vs l10n "Grok CLI"
    'qoder-cn': (true, false), // en "Qoder CN" matches; zh "Qoder 国内版" differs
  };

  test('CLI display name agrees across l10n and agent metadata', () {
    final en = AppLocalizationsEn();
    final zh = AppLocalizationsZh();

    for (final id in AppAgentRegistry.instance.builtInIds) {
      final agent = AppAgentRegistry.instance.metadata(id.value)!.displayName;
      final enMatches = en.appProviderToolLabel(id) == agent;
      final zhMatches = zh.appProviderToolLabel(id) == agent;

      final expected = known[id.value];
      if (expected == null) {
        expect(
          (enMatches, zhMatches),
          (true, true),
          reason:
              '${id.value}: l10n name must equal agent displayName "$agent"; '
              'if this is an intentional dual-track gap, register it in [known]',
        );
      } else {
        expect(
          (enMatches, zhMatches),
          expected,
          reason:
              '${id.value}: divergence changed. Update [known] — or, if the gap '
              'was fixed, remove this entry.',
        );
      }
    }
  });

  test('known divergence table only lists real gaps', () {
    final builtIn = {
      for (final id in AppAgentRegistry.instance.builtInIds) id.value,
    };
    for (final id in known.keys) {
      expect(builtIn, contains(id), reason: '$id is not a built-in identity');
    }
  });
}
