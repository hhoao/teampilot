import 'package:teampilot_common/agent_id.dart';
import '../../../../utils/logging/logger.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../cli/registry/agent_ports/app_agent_registry.dart';
import '../../../terminal/terminal_session.dart';

typedef MemberPtyWriter = void Function(TerminalSession shell, String text);

/// Orchestrates per-member turn interrupt: abort pending inject, then PTY steps
/// from [TerminalBehaviorCapability].
final class MemberTurnInterruptService {
  MemberTurnInterruptService({
    required AppAgentRegistry cliToolRegistry,
    required void Function(String sessionId, String memberId) abortMemberInject,
    Future<void> Function(Duration delay)? delay,
    MemberPtyWriter? writePty,
  }) : _cliToolRegistry = cliToolRegistry,
       _abortMemberInject = abortMemberInject,
       _delay = delay ?? Future<void>.delayed,
       _writePty = writePty ?? ((shell, text) => shell.input.writeToPty(text));

  final AppAgentRegistry _cliToolRegistry;
  final void Function(String sessionId, String memberId) _abortMemberInject;
  final Future<void> Function(Duration delay) _delay;
  final MemberPtyWriter _writePty;

  Future<void> interrupt({
    required String sessionId,
    required String memberId,
    required TerminalSession? shell,
    required AgentIdentityRef cli,
  }) async {
    // Always abort in-flight inject first — including Starting, when the shell
    // is not connected yet but a History continue may already be queued.
    _abortMemberInject(sessionId, memberId);

    if (shell == null || !shell.isConnected) {
      appLogger.d(
        '[turn-interrupt] skip PTY $sessionId:$memberId — shell not connected',
      );
      return;
    }

    final cap = _cliToolRegistry
        .executionCapability<TerminalBehaviorCapability>(cli);
    if (cap == null || !cap.supportsTurnInterrupt) {
      appLogger.d(
        '[turn-interrupt] skip $sessionId:$memberId — no turn interrupt for $cli',
      );
      return;
    }

    final plan = cap.interruptPlan;
    for (var i = 0; i < plan.steps.length; i++) {
      _writePty(shell, plan.steps[i]);
      final isLast = i == plan.steps.length - 1;
      if (!isLast && plan.gapBetweenSteps > Duration.zero) {
        await _delay(plan.gapBetweenSteps);
      }
    }
  }
}
