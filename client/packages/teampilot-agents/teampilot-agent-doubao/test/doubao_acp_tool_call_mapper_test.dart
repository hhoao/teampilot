import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_doubao/teampilot_agent_doubao.dart';

void main() {
  const mapper = DoubaoAcpToolCallMapper();

  test('doubao-acp bash title becomes the shell tool', () {
    final mapped = mapper.mapToolCall(
      name: 'execute',
      title: 'bash',
      args: const {'command': 'ls'},
    );

    expect(mapped?.toolName, 'bash');
  });

  test('read_file is not guessed into read', () {
    expect(
      mapper.mapToolCall(
        name: 'read',
        title: 'read_file',
        args: const {'file_path': '/tmp/a.dart'},
      ),
      isNull,
    );
  });
}
