import 'package:teampilot_common/agent_id.dart';
import 'package:ai_message_core/ai_message_core.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../cli/registry/agent_ports/agent_catalog.dart';

/// Resolves on-disk transcript bytes for a seat CLI into an [AiTranscriptBundle].
class AiHistoryLocator {
  AiHistoryLocator({AgentCapabilityCatalog? registry})
    : _registry = registry ?? AgentCatalog.instance;

  final AgentCapabilityCatalog _registry;

  Future<AiTranscriptBundle?> locate({
    required SessionHistoryContext ctx,
    required AgentIdentityRef cli,
  }) {
    final cap = _registry.capability<AiHistoryCapability>(cli);
    if (cap == null) {
      throw StateError(
        'AiHistoryCapability missing for launch CLI ${cli.value}',
      );
    }
    return cap.locate(ctx);
  }
}
