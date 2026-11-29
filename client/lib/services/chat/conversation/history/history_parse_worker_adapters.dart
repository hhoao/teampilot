import 'package:ai_message_core/ai_message_core.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'history_parse_worker.dart';

/// Isolate-safe capabilities resolved from package-owned history definitions.
final class HistoryParseWorkerCapabilities {
  factory HistoryParseWorkerCapabilities.fromRegistry(
    AgentExecutionCapabilities registry,
  ) {
    final adapters = <String, AiTranscriptAdapter>{};
    final enrichers = <String, ToolResultEnricher>{};
    for (final definition in registry.all) {
      for (final capability in registry.capabilitiesOf<AiHistoryCapability>(
        definition.id,
      )) {
        adapters.putIfAbsent(capability.adapter.id, () => capability.adapter);
        final enricher = capability.toolResultEnricher;
        final workerId = enricher.workerId;
        if (workerId != null) {
          enrichers.putIfAbsent(workerId, () => enricher);
        }
      }
    }
    return HistoryParseWorkerCapabilities(
      adapters: Map.unmodifiable(adapters),
      enrichers: Map.unmodifiable(enrichers),
    );
  }

  const HistoryParseWorkerCapabilities({
    required this.adapters,
    required this.enrichers,
  });

  final Map<String, AiTranscriptAdapter> adapters;
  final Map<String, ToolResultEnricher> enrichers;
}

Future<HistoryParseResult> parseHistoryBundleInWorker({
  required HistoryParseWorkerCapabilities capabilities,
  required String adapterId,
  required AiTranscriptBundle bundle,
  String? workerEnricherId,
  String? sourceToken,
  String? rootTranscriptPath,
}) async {
  final adapter = capabilities.adapters[adapterId];
  if (adapter == null) {
    throw UnsupportedError('No history worker adapter for "$adapterId"');
  }

  final parseSw = Stopwatch()..start();
  final messages = await adapter.parse(bundle);
  parseSw.stop();

  final enricher = workerEnricherId == null
      ? null
      : capabilities.enrichers[workerEnricherId];
  if (workerEnricherId != null && enricher == null) {
    throw UnsupportedError(
      'No history worker enricher for "$workerEnricherId"',
    );
  }
  if (enricher == null) {
    return HistoryParseResult(messages: messages, parseTime: parseSw.elapsed);
  }

  final enrichSw = Stopwatch()..start();
  if (!_needsToolResultEnrichment(messages, enricher)) {
    enrichSw.stop();
    return HistoryParseResult(messages: messages, parseTime: parseSw.elapsed);
  }
  final enriched = await enricher.enrich(
    messages: messages,
    ctx: null,
    rootTranscriptPath: rootTranscriptPath,
    bundle: bundle,
    sourceToken: sourceToken,
  );
  enrichSw.stop();
  return HistoryParseResult(
    messages: enriched,
    indexSnapshot: enricher is ToolResultIndexCache
        ? (enricher as ToolResultIndexCache).exportIndex()
        : null,
    parseTime: parseSw.elapsed,
    enrichTime: enrichSw.elapsed,
  );
}

bool _needsToolResultEnrichment(
  List<AiMessage> messages,
  ToolResultEnricher enricher,
) {
  for (final message in messages) {
    for (final part in message.parts) {
      if (part is AiToolCallPart && enricher.needsEnrichment(part)) {
        return true;
      }
    }
  }
  return false;
}
