import 'package:teampilot_common/agent_id.dart';
import 'package:ai_message_core/ai_message_core.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';

/// Resolves on-disk transcript bytes for a seat CLI into an [AiTranscriptBundle].
class AiHistoryLocator {
  AiHistoryLocator({required AgentExecutionCapabilities registry})
    : _registry = registry;

  final AgentExecutionCapabilities _registry;

  Future<AiTranscriptBundle?> locate({
    required SessionHistoryContext ctx,
    required AgentId cli,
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
