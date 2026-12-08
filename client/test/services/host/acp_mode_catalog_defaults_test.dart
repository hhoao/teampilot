import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Keeps the two ACP capabilities in step across the built-in agents.
///
/// A package that publishes a mode table owns the vocabulary, so it is also
/// the only place that can name the mode a fresh (or pre-field) seat starts
/// in. Splitting the two lets a seat open in the agent's own default — the
/// "old sessions are Always Ask again" bug — without any test noticing.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every ACP mode catalog also declares its default mode', () {
    final catalog = AgentCatalog()..configureForTestWithNoopPorts();
    final withModes = catalog
        .withCapability<AcpModeCatalogCapability>()
        .toList(growable: false);
    expect(
      withModes,
      isNotEmpty,
      reason: 'the built-in catalog lost every ACP mode table',
    );

    for (final definition in withModes) {
      final id = definition.id;
      final modes = catalog
          .capability<AcpModeCatalogCapability>(id)!
          .declaredModes;
      expect(modes, isNotEmpty, reason: '$id declares an empty mode table');

      final defaults = catalog.capability<AcpPreferenceDefaultsCapability>(id);
      expect(
        defaults,
        isNotNull,
        reason: '$id has a mode table but no preferred defaults',
      );
      final mode = defaults!.preferredAcpValues['mode'];
      expect(
        mode,
        isNotNull,
        reason: '$id must name the mode a seat without a stored pick starts in',
      );
      expect(
        modes.map((entry) => entry.id),
        contains(mode),
        reason: '$id defaults to a mode it never advertises',
      );
      expect(
        modes.firstWhere((entry) => entry.id == mode).requiresFullAccess,
        isTrue,
        reason:
            '$id would show $mode to an ask seat but never restore it there',
      );
      expect(
        visibleAcpPreferenceDefaults(
          defaults.preferredAcpValues,
          fullAccess: false,
        )['mode'],
        isNull,
        reason: '$id must not pre-apply its mode under the ask policy',
      );
    }
  });
}
