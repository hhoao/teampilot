import '../agent_capability.dart';

/// Transitional alias kept for the legacy CLI registry (Spec 1/1B).
///
/// A capability interface moved into this package must remain the same type as
/// the app-side marker so it still satisfies `CliToolDefinition.capabilities`
/// (`Iterable<CliCapability>`) during the migration. Spec 10 removes the alias
/// with the global `Agent*` rename.
typedef CliCapability = AgentCapability;
