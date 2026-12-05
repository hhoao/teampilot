import 'package:equatable/equatable.dart';

import 'resource_diagnostic.dart';

enum ApplyStatus { completed, needsRecovery }

final class AppliedOperation extends Equatable {
  const AppliedOperation({
    required this.operationId,
    this.path,
    this.contentSha256,
  });

  final String operationId;
  final String? path;
  final String? contentSha256;

  @override
  List<Object?> get props => [operationId, path, contentSha256];
}

final class ApplyResult extends Equatable {
  ApplyResult({
    required this.status,
    Iterable<AppliedOperation> applied = const [],
    Iterable<String> skipped = const [],
    Map<String, String> environment = const {},
    Iterable<AgentDiagnostic> diagnostics = const [],
  }) : applied = List.unmodifiable(applied),
       skipped = List.unmodifiable(skipped),
       environment = Map<String, String>.unmodifiable(environment),
       diagnostics = List.unmodifiable(diagnostics);

  final ApplyStatus status;
  final List<AppliedOperation> applied;
  final List<String> skipped;
  final Map<String, String> environment;
  final List<AgentDiagnostic> diagnostics;

  @override
  List<Object?> get props => [
    status,
    applied,
    skipped,
    environment,
    diagnostics,
  ];

  factory ApplyResult.fromJson(Map<String, Object?> json) => ApplyResult(
    status: ApplyStatus.values.byName(json['status']! as String),
    applied: [
      for (final raw in json['applied'] as List<Object?>? ?? const [])
        AppliedOperation(
          operationId: (raw as Map<String, Object?>)['id']! as String,
          path: raw['path'] as String?,
          contentSha256: raw['sha256'] as String?,
        ),
    ],
    skipped: List<String>.from(json['skipped'] as List<Object?>? ?? const []),
    environment: Map<String, String>.from(
      json['environment'] as Map? ?? const {},
    ),
    diagnostics: [
      for (final raw in json['diagnostics'] as List<Object?>? ?? const [])
        AgentDiagnostic(
          code: (raw as Map<String, Object?>)['code']! as String,
          message: raw['message']! as String,
          severity: DiagnosticSeverity.values.byName(
            raw['severity'] as String? ?? 'error',
          ),
        ),
    ],
  );

  Map<String, Object?> toJson() => {
    'status': status.name,
    'applied': [
      for (final operation in applied)
        {
          'id': operation.operationId,
          'path': operation.path,
          'sha256': operation.contentSha256,
        },
    ],
    'skipped': skipped,
    'environment': environment,
    'diagnostics': [
      for (final diagnostic in diagnostics)
        {
          'code': diagnostic.code,
          'message': diagnostic.message,
          'severity': diagnostic.severity.name,
        },
    ],
  };
}
