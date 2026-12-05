import 'package:teampilot_agent_headless/teampilot_agent_headless.dart';
import 'package:test/test.dart';

void main() {
  test('package exposes immutable protocol values', () {
    expect(
      const HeadlessProtocolConfig(timeout: Duration(seconds: 1)),
      const HeadlessProtocolConfig(timeout: Duration(seconds: 1)),
    );
    expect(const HeadlessOutput(line: 'ok'), const HeadlessOutput(line: 'ok'));
    expect(
      const RawHeadlessOutputDecoder().finalize(
        rawStdout: ' ok \n',
        stderr: '',
        exitCode: 0,
      ),
      const HeadlessResult(
        text: 'ok',
        rawStdout: ' ok \n',
        stderr: '',
        exitCode: 0,
      ),
    );
  });
}
