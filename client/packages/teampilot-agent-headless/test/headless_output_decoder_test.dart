import 'dart:convert';

import 'package:teampilot_agent_headless/teampilot_agent_headless.dart';
import 'package:test/test.dart';

void main() {
  test('raw decoder preserves stdout and falls back to trimmed text', () {
    const decoder = RawHeadlessOutputDecoder();

    expect(decoder.decode('hello'), const HeadlessOutput(line: 'hello'));
    expect(
      decoder.finalize(
        rawStdout: '  hello\nworld  ',
        stderr: 'warning',
        exitCode: 0,
      ),
      const HeadlessResult(
        text: 'hello\nworld',
        rawStdout: '  hello\nworld  ',
        stderr: 'warning',
        exitCode: 0,
      ),
    );
  });

  test('agent decoder can unwrap a terminal JSON result', () {
    final decoder = _JsonResultDecoder();

    expect(
      decoder.decode('{"type":"result","result":"answer"}'),
      const HeadlessOutput(
        line: '{"type":"result","result":"answer"}',
        resultText: 'answer',
      ),
    );
    expect(
      decoder.finalize(rawStdout: 'raw', stderr: '', exitCode: 0).text,
      'answer',
    );
  });

  test('decoder finalization can fail explicitly', () {
    final decoder = _FailingDecoder();

    expect(
      () => decoder.finalize(rawStdout: '', stderr: '', exitCode: 0),
      throwsStateError,
    );
  });
}

final class _JsonResultDecoder implements HeadlessOutputDecoder {
  String? _result;

  @override
  HeadlessOutput decode(String line) {
    final decoded = jsonDecode(line);
    if (decoded is Map && decoded['type'] == 'result') {
      _result = decoded['result'] as String;
      return HeadlessOutput(line: line, resultText: _result);
    }
    return HeadlessOutput(line: line);
  }

  @override
  HeadlessResult finalize({
    required String rawStdout,
    required String stderr,
    required int exitCode,
  }) => HeadlessResult(
    text: _result ?? rawStdout.trim(),
    rawStdout: rawStdout,
    stderr: stderr,
    exitCode: exitCode,
  );
}

final class _FailingDecoder implements HeadlessOutputDecoder {
  @override
  HeadlessOutput decode(String line) => HeadlessOutput(line: line);

  @override
  HeadlessResult finalize({
    required String rawStdout,
    required String stderr,
    required int exitCode,
  }) => throw StateError('bad result');
}
