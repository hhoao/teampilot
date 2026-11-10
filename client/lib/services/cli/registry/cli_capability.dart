import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Transitional alias (Spec 1/1B): the app-side capability marker and the
/// agent-api capability marker must be the same type, so a capability
/// interface moved into `teampilot-agent-api` still satisfies
/// `CliToolDefinition.capabilities` (`Iterable<CliCapability>`) during the
/// migration. Spec 10 removes this alias with the global `Agent*` rename.
typedef CliCapability = AgentCapability;
