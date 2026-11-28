import 'package:flutter_alacritty/flutter_alacritty.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/chat/runtime/pty/terminal_activity_tracker.dart';
import 'package:teampilot/services/chat/runtime/pty/member_turn_interrupt_service.dart';
import 'package:teampilot/services/chat/runtime/pty/terminal_launch_controller.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../support/rust_lib_test_init.dart';
import '../../support/in_memory_filesystem.dart';

class _FakeShell extends TerminalSession {
  _FakeShell({required this.connected})
    : super(
        executable: 'unused',
        validateLaunch: false,
        parseExecutable: false,
        launchController: TerminalLaunchController(
          engine: TerminalEngine(config: TerminalConfig.defaults()),
          activityTracker: TerminalActivityTracker(),
          defaultExecutable: 'unused',
          startupDeadline: const Duration(seconds: 5),
          confirmFallback: const Duration(milliseconds: 50),
          validateLaunch: false,
        ),
        fs: InMemoryFilesystem(),
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
      );

  final bool connected;

  @override
  bool get isConnected => connected;
}

void main() {
  setUpAll(initRustLibForTests);
  test('writes Ctrl+C and aborts inject first', () async {
    final aborted = <String>[];
    final writes = <String>[];
    final service = MemberTurnInterruptService(
      cliToolRegistry: AgentCatalog.instance.executionCapabilities,
      abortMemberInject: (s, m) => aborted.add('$s:$m'),
      writePty: (_, text) => writes.add(text),
    );
    await service.interrupt(
      sessionId: 's1',
      memberId: 'm1',
      shell: _FakeShell(connected: true),
      cli: const AgentId('claude'),
    );
    expect(aborted, ['s1:m1']);
    expect(writes, ['\x03']);
  });

  test('aborts inject but skips PTY when shell disconnected', () async {
    final aborted = <String>[];
    final writes = <String>[];
    final service = MemberTurnInterruptService(
      cliToolRegistry: AgentCatalog.instance.executionCapabilities,
      abortMemberInject: (s, m) => aborted.add('$s:$m'),
      writePty: (_, text) => writes.add(text),
    );
    await service.interrupt(
      sessionId: 's1',
      memberId: 'm1',
      shell: _FakeShell(connected: false),
      cli: const AgentId('claude'),
    );
    expect(aborted, ['s1:m1']);
    expect(writes, isEmpty);
  });

  test(
    'aborts inject when shell is null (starting / not connected yet)',
    () async {
      final aborted = <String>[];
      final writes = <String>[];
      final service = MemberTurnInterruptService(
        cliToolRegistry: AgentCatalog.instance.executionCapabilities,
        abortMemberInject: (s, m) => aborted.add('$s:$m'),
        writePty: (_, text) => writes.add(text),
      );
      await service.interrupt(
        sessionId: 's1',
        memberId: 'm1',
        shell: null,
        cli: const AgentId('claude'),
      );
      expect(aborted, ['s1:m1']);
      expect(writes, isEmpty);
    },
  );
}
