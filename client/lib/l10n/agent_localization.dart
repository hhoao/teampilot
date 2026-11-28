import 'package:teampilot_common/teampilot_common.dart';

import '../services/cli/agent_capability_catalog.dart';
import '../services/host/agent_catalog.dart';
import 'l10n_extensions.dart';

export 'l10n_extensions.dart';

extension AgentLocalizationsX on AppLocalizations {
  /// Resolves an agent-owned message under its engine namespace.
  String agentText(
    AgentId id,
    String key, {
    Map<Symbol, Object?> namedArgs = const {},
    String? fallback,
    AgentCapabilityCatalog? catalog,
  }) {
    final namespace = (catalog ?? AgentCatalog.instance)
        .tryGet(id)
        ?.manifest
        .engineId;
    if (namespace == null || namespace.isEmpty) return fallback ?? key;
    return translationText(
      '$namespace.$key',
      namedArgs: namedArgs,
      fallback: fallback ?? key,
    );
  }
}
