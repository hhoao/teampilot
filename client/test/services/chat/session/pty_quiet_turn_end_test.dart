import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/runtime/pty/pty_quiet_turn_end.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('Cursor PTY quiet ends the turn; Claude does not', () {
    expect(ptyQuietEndsTurn(const AgentId('cursor')), isTrue);
    expect(ptyQuietEndsTurn(const AgentId('claude')), isFalse);
    expect(ptyQuietEndsTurn(const AgentId('codex')), isFalse);
  });
}
