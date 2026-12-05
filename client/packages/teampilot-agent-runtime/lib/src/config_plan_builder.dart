import 'package:collection/collection.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

final class ConfigPlanBuilder {
  const ConfigPlanBuilder({required this.addressing});

  /// The plane the snapshot's paths are spelled for. Sourced from the
  /// filesystem the plan will be applied through, never inferred here.
  final PathAddressing addressing;

  ApplyPlan build(ResourceSnapshot snapshot) {
    if (snapshot.hasErrors) {
      throw const PlanApplyException(
        'ResourceSnapshot contains errors',
        code: 'resource_snapshot_invalid',
      );
    }
    if (snapshot.configRoot.trim().isEmpty) {
      throw const PlanApplyException(
        'ResourceSnapshot configRoot is required',
        code: 'config_root_missing',
      );
    }
    final operations = <ConfigOperation>[];
    final blobs = <String, PlanBlob>{};
    final operationIds = <String>{};
    for (final contribution in snapshot.contributions) {
      for (final operation in contribution.operations) {
        if (operation.id.trim().isEmpty || !operationIds.add(operation.id)) {
          throw PlanApplyException(
            'Duplicate or empty config operation id: ${operation.id}',
            code: 'invalid_operation_id',
          );
        }
        operations.add(operation);
      }
      for (final blob in contribution.config.blobs) {
        final previous = blobs[blob.digest];
        if (previous != null &&
            !const ListEquality<int>().equals(previous.bytes, blob.bytes)) {
          throw PlanApplyException(
            'Blob digest collision: ${blob.digest}',
            code: 'blob_digest_collision',
          );
        }
        blobs[blob.digest] = blob;
      }
    }
    return ApplyPlan(
      workRoot: RootedPath.inPlane(snapshot.configRoot, addressing: addressing),
      operations: operations,
      blobs: blobs.values,
    );
  }
}
