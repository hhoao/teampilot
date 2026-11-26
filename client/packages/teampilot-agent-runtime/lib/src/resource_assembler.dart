import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

final class NeutralResourceAssembler {
  const NeutralResourceAssembler(this.providers);

  final List<ResourceProvider> providers;

  Future<ResourceSnapshot> assemble({
    required WorkTargetRef target,
    required String configRoot,
    required Iterable<ResourceRequest> requests,
  }) async {
    final orderedRequests = List<ResourceRequest>.unmodifiable(requests);
    final contributions = <ResourceContribution>[];
    final diagnostics = <AgentDiagnostic>[];
    final contributionIds = <String>{};
    final conflictOwners = <String, ResourceProvenance>{};

    for (final request in orderedRequests) {
      var provided = false;
      for (final provider in providers) {
        try {
          final produced = await provider.provide(request);
          if (produced.isNotEmpty) provided = true;
          for (final contribution in produced) {
            if (contribution.requestId != request.id) {
              diagnostics.add(
                AgentDiagnostic(
                  code: 'resource_request_mismatch',
                  message:
                      '${contribution.id} does not belong to ${request.id}',
                  provenance: contribution.provenance,
                ),
              );
              continue;
            }
            if (!contributionIds.add(contribution.id)) {
              diagnostics.add(
                AgentDiagnostic(
                  code: 'duplicate_resource_id',
                  message: 'Duplicate resource contribution ${contribution.id}',
                  provenance: contribution.provenance,
                ),
              );
              continue;
            }
            final conflictKey = contribution.conflictKey;
            if (conflictKey != null) {
              final previous = conflictOwners[conflictKey];
              if (previous != null) {
                diagnostics.add(
                  AgentDiagnostic(
                    code: 'resource_conflict',
                    message: 'Conflicting resource key $conflictKey',
                    provenance: contribution.provenance,
                    conflict: ResourceConflict(
                      key: conflictKey,
                      left: previous,
                      right: contribution.provenance,
                    ),
                  ),
                );
              } else {
                conflictOwners[conflictKey] = contribution.provenance;
              }
            }
            contributions.add(contribution);
          }
        } on Object catch (error) {
          diagnostics.add(
            AgentDiagnostic(
              code: 'resource_provider_failed',
              message: 'Resource provider failed for ${request.id}: $error',
            ),
          );
        }
      }
      if (!provided) {
        diagnostics.add(
          AgentDiagnostic(
            code: 'resource_unsupported',
            message:
                'No resource provider supports ${request.kind.name}:${request.id}',
          ),
        );
      }
    }

    return ResourceSnapshot(
      targetId: target.id,
      configRoot: configRoot,
      pathStyle: target.pathStyle,
      requests: orderedRequests,
      contributions: contributions,
      diagnostics: diagnostics,
    );
  }
}
