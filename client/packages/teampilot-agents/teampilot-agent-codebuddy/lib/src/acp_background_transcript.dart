import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'subagent_side_resolver.dart';

/// Incremental reader for a CodeBuddy ACP session transcript.
///
/// The CLI writes `$CODEBUDDY_CONFIG_DIR/projects/<bucket>/<session id>.jsonl`
/// — the same layout Claude's adapter uses, and the file `session/load` reads
/// back. Tail it instead of replaying the whole session over ACP when the
/// out-of-turn watch needs to notice a resumed run.
///
/// One difference from Claude: tool calls are their own `function_call` /
/// `function_call_result` records rather than blocks inside a message. The
/// shared parser below handles that, and the tail reader coalesces adjacent
/// assistant records into one message.
final class CodebuddyAcpBackgroundTranscriptSource
    extends ProjectsJsonlBackgroundTranscriptSource {
  CodebuddyAcpBackgroundTranscriptSource({
    required super.fs,
    required super.sessionToolDir,
    required super.sessionId,
  }) : super(lineAppend: appendCodebuddyJsonlEvent, fallbackPrefix: 'codebuddy');
}
