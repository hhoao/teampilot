// Contract lives in package:teampilot_agent_api/history (Spec 1/1B-7, §5.2).
// Re-export keeps all existing relative imports resolving without changes.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        NoOpToolResultEnricher,
        ToolResultEnricher,
        ToolResultIndexCache,
        ToolResultIndexSnapshotApplier,
        defaultToolResultNeedsEnrichment;
