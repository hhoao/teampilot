import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Gemini ACP tool mapping.
///
/// No captured Gemini `tool_call` payload is in the repo (`docs/cli-formats`
/// records the schema gap). This mapper therefore matches nothing. Add a case
/// from a real `session/update` before a Gemini tool can become a bubble.
/// ACP kinds such as `execute` are not guessed into `bash`.
final class GeminiAcpToolCallMapper implements AcpToolCallMapper {
  const GeminiAcpToolCallMapper();

  @override
  AcpMappedToolCall? mapToolCall({
    required String name,
    String? title,
    Map<String, Object?>? args,
  }) {
    return null;
  }
}
