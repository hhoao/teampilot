/// Narrow entrypoint for the identity value type.
///
/// Import this instead of the `teampilot_common.dart` barrel when a file only
/// needs [AgentId]: the barrel re-exports unrelated models (agent status, hook
/// events, …), which makes an existing targeted import redundant.
export 'src/agent_id.dart';
