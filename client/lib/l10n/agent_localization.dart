import 'package:teampilot_common/teampilot_common.dart';

import '../services/cli/agent_capability_catalog.dart';
import 'l10n_extensions.dart';

export 'l10n_extensions.dart';

extension AgentLocalizationsX on AppLocalizations {
  /// Resolves an agent-owned message under its engine namespace.
  String agentText(
    AgentId id,
    String key, {
    Map<Symbol, Object?> namedArgs = const {},
    String? cliName,
    String? fallback,
    required AgentCapabilityCatalog catalog,
  }) {
    final namespace = catalog.tryGet(id)?.manifest.engineId;
    if (namespace == null || namespace.isEmpty) return fallback ?? key;
    return translationText(
      '$namespace.$key',
      namedArgs: {if (cliName != null) #cliName: cliName, ...namedArgs},
      fallback: fallback ?? key,
    );
  }
}
