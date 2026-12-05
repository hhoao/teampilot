import 'package:equatable/equatable.dart';

enum ResourceKind { skill, mcp, prompt, hook, plugin, other }

enum DiagnosticSeverity { info, warning, error }

final class ResourceProvenance extends Equatable {
  const ResourceProvenance({
    required this.sourceId,
    required this.kind,
    this.origin,
  });

  final String sourceId;
  final ResourceKind kind;
  final String? origin;

  @override
  List<Object?> get props => [sourceId, kind, origin];
}

final class ResourceConflict extends Equatable {
  const ResourceConflict({
    required this.key,
    required this.left,
    required this.right,
  });

  final String key;
  final ResourceProvenance left;
  final ResourceProvenance right;

  @override
  List<Object?> get props => [key, left, right];
}

final class AgentDiagnostic extends Equatable {
  const AgentDiagnostic({
    required this.code,
    required this.message,
    this.severity = DiagnosticSeverity.error,
    this.provenance,
    this.conflict,
  });

  final String code;
  final String message;
  final DiagnosticSeverity severity;
  final ResourceProvenance? provenance;
  final ResourceConflict? conflict;

  @override
  List<Object?> get props => [code, message, severity, provenance, conflict];
}
