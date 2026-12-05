import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/runtime/member_turn_idle_sync.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';

import '../../support/in_memory_filesystem.dart';

class _RunningShell extends TerminalSession {
  _RunningShell()
    : super(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executable: 'true',
        validateLaunch: false,
        fs: InMemoryFilesystem(),
      );

  @override
  bool get isRunning => true;
}

void main() {
  test('ends turn when fingerprint unchanged for idleAfter', () async {
    final shell = _RunningShell();
    final wasInTurn = <String, bool>{};
    var ended = false;

    shell.activityTracker.reset();
    MemberTurnIdleSync.tick(
      turnKey: 'tab:m',
      inTurn: true,
      shell: shell,
      wasInTurn: wasInTurn,
      endTurn: () => ended = true,
    );
    shell.activityTracker.notePtyBytes(
      const [0x6f, 0x75, 0x74], // "out"
      DateTime.now().subtract(const Duration(seconds: 5)),
    );

    expect(
      MemberTurnIdleSync.tick(
        turnKey: 'tab:m',
        inTurn: true,
        shell: shell,
        wasInTurn: wasInTurn,
        endTurn: () => ended = true,
      ),
      isFalse,
    );
    expect(ended, isTrue);
  });

  test('does not end turn immediately after latch', () {
    final shell = _RunningShell();
    final wasInTurn = <String, bool>{};
    var ended = false;

    expect(
      MemberTurnIdleSync.tick(
        turnKey: 'tab:m',
        inTurn: true,
        shell: shell,
        wasInTurn: wasInTurn,
        endTurn: () => ended = true,
      ),
      isTrue,
      reason: 'within idleAfter after latch, no PTY yet',
    );
    expect(ended, isFalse);
  });
}
