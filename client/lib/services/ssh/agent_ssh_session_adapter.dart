import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../chat/runtime/pty/ssh_pty_transport.dart';
import 'ssh_member_session.dart';

final class AgentSshSessionAdapter implements AgentSshSession {
  const AgentSshSessionAdapter(this.session);

  final SshMemberSession session;

  @override
  Future<String> run(String command) => session.run(command);

  @override
  Future<AgentSshCommandResult> runWithResult(String command) async {
    final result = await session.runWithResult(command);
    return AgentSshCommandResult(
      exitCode: result.exitCode,
      stdout: result.stdout,
      stderr: result.stderr,
    );
  }

  @override
  Future<void> close() => session.close();

  @override
  Future<AgentTerminalTransport> openPty({
    required String command,
    required int columns,
    required int rows,
  }) async {
    final channel = await session.openPty(
      command: command,
      columns: columns,
      rows: rows,
    );
    return SshPtyTransport(channel: channel);
  }
}
