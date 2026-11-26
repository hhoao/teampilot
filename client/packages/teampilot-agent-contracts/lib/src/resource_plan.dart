import 'package:equatable/equatable.dart';

import 'apply_plan.dart';
import 'config_operation.dart';
import 'resource_diagnostic.dart';

export 'resource_diagnostic.dart';

final class ResourceRequest extends Equatable {
  ResourceRequest({
    required this.id,
    required this.kind,
    Map<String, Object?> payload = const {},
  }) : payload = _freezePayload(payload);

  final String id;
  final ResourceKind kind;
  final Map<String, Object?> payload;

  @override
  List<Object?> get props => [id, kind, payload];
}

final class ResourceContribution extends Equatable {
  ResourceContribution({
    required this.id,
    required this.requestId,
    required this.provenance,
    required ConfigPlan config,
    this.conflictKey,
  }) : config = config,
       operations = List.unmodifiable(config.operations);

  final String id;
  final String requestId;
  final ResourceProvenance provenance;
  final ConfigPlan config;
  final String? conflictKey;
  final List<ConfigOperation> operations;

  @override
  List<Object?> get props => [
    id,
    requestId,
    provenance,
    operations,
    conflictKey,
  ];
}

final class ResourceSnapshot extends Equatable {
  ResourceSnapshot({
    required this.targetId,
    required this.configRoot,
    required this.pathStyle,
    Iterable<ResourceRequest> requests = const [],
    Iterable<ResourceContribution> contributions = const [],
    Iterable<AgentDiagnostic> diagnostics = const [],
  }) : requests = List.unmodifiable(requests),
       contributions = List.unmodifiable(contributions),
       diagnostics = List.unmodifiable(diagnostics);

  final String targetId;
  final String configRoot;
  final PlanPathStyle pathStyle;
  final List<ResourceRequest> requests;
  final List<ResourceContribution> contributions;
  final List<AgentDiagnostic> diagnostics;

  @override
  List<Object?> get props => [
    targetId,
    configRoot,
    pathStyle,
    requests,
    contributions,
    diagnostics,
  ];

  bool get hasErrors => diagnostics.any(
    (diagnostic) => diagnostic.severity == DiagnosticSeverity.error,
  );
}

abstract interface class ResourceProvider {
  Future<List<ResourceContribution>> provide(ResourceRequest request);
}

Map<String, Object?> _freezePayload(Map<String, Object?> payload) =>
    Map<String, Object?>.unmodifiable({
      for (final entry in payload.entries) entry.key: _freezeValue(entry.value),
    });

Object? _freezeValue(Object? value) => switch (value) {
  final Map map => _freezePayload(Map<String, Object?>.from(map)),
  final List list => List<Object?>.unmodifiable(list.map(_freezeValue)),
  _ => value,
};
