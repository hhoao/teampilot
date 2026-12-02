import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// CodeBuddy ACP tool mapping.
///
/// No captured CodeBuddy `tool_call` payload is in the repo. This mapper
/// matches nothing until a real `session/update` is added here. ACP kinds
/// such as `execute` are not guessed into `bash`.
final class CodebuddyAcpToolCallMapper implements AcpToolCallMapper {
  const CodebuddyAcpToolCallMapper();

  @override
  AcpMappedToolCall? mapToolCall({
    required String name,
    String? title,
    Map<String, Object?>? args,
  }) {
    return null;
  }
}
