import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_doubao/teampilot_agent_doubao.dart';

void main() {
  test('embedded adapter script matches adapter/doubao-acp.mjs', () {
    final file = _adapterSource();
    // The embedded constant is the LF source. A Windows checkout may convert
    // the file to CRLF (git autocrlf), which is a checkout artifact, not drift.
    final source = file.readAsStringSync().replaceAll('\r\n', '\n');
    expect(doubaoAcpScript, source);
    expect(doubaoAcpScript, contains('createSessionController'));
    expect(doubaoAcpScript, isNot(contains("'''")));
  });
}

File _adapterSource() {
  final candidates = [
    File('adapter/doubao-acp.mjs'),
    File(
      'packages/teampilot-agents/teampilot-agent-doubao/adapter/doubao-acp.mjs',
    ),
  ];
  return candidates.firstWhere(
    (file) => file.existsSync(),
    orElse: () => candidates.first,
  );
}
