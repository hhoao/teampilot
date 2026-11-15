import 'package:teampilot_common/agent_id.dart';
import 'package:ai_message_core/ai_message_core.dart';

import '../../../cli/registry/capabilities/ai_history_capability.dart';
import '../../../cli/registry/cli_tool_registry.dart';
import 'session_history_context.dart';

/// Resolves on-disk transcript bytes for a seat CLI into an [AiTranscriptBundle].
class AiHistoryLocator {
  AiHistoryLocator({CliToolRegistry? registry})
    : _registry = registry ?? CliToolRegistry.builtIn();

  final CliToolRegistry _registry;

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
