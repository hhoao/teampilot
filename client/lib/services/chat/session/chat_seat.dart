import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show SeatBinding;

import '../../../cubits/session/acp/acp_chat_runtime_cubit.dart';
import '../../agent_runtime/production_tui_session_runtime.dart';
import '../../ssh/ssh_member_session.dart';
import '../../terminal/terminal_session.dart';
import '../team_bus/remote/remote_bus_mount.dart';

/// One member/session seat owned by a [ChatTab].
///
/// Replaces the former parallel transport maps (`shells`,
/// `acpRuntimes`, `sshSessions`, `busMounts`,
/// `tuiRuntimes`): a seat has at most one binding and the UI surfaces
/// attached to that binding.
final class ChatSeat {
  ChatSeat();

  /// Runtime-issued identity of the live seat, when the package runtime has
  /// opened one.
  SeatBinding? get binding =>
      acpRuntime?.seatBinding ?? tuiRuntime?.binding;

  TerminalSession? shell;
  PackageTuiExecutionRuntime? tuiRuntime;
  AcpChatRuntimeCubit? acpRuntime;
  SshMemberSession? sshSession;
  RemoteBusMount? remoteBusMount;

  bool get isEmpty => binding == null && shell == null;

  /// Closes the session-plane SSH connection and its reverse-tunnel mount.
  Future<void> closeRemotePlane() async {
    await remoteBusMount?.close();
    remoteBusMount = null;
    await sshSession?.close();
    sshSession = null;
  }

  /// Closes every runtime surface attached to this seat.
  Future<void> close() async {
    await closeRemotePlane();
    await tuiRuntime?.close();
    tuiRuntime = null;
    await acpRuntime?.close();
    acpRuntime = null;
    shell = null;
  }
}