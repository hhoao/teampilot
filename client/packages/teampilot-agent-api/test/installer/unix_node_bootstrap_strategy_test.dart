import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  group('UnixNodeBootstrapComposer', () {
    test('default order is Termux then glibc tarball', () {
      final script = UnixNodeBootstrapComposer.compose(
        version: 'v24.15.0',
        legacyGlibcVersion: 'v22.23.1',
        toolchainBase: r'$HOME/.local/share/com.hhoa.teampilot/toolchain/node',
      );
      expect(script, contains('pkg install -y nodejs'));
      expect(script, contains('nodejs.org/dist/'));
      final termuxIdx = script.indexOf('pkg install -y nodejs');
      final extractIdx = script.indexOf(r'tar -xJf "$tmp/$archive"');
      expect(extractIdx, greaterThan(termuxIdx));
    });

    test('custom strategies replace the default chain', () {
      final script = UnixNodeBootstrapComposer.compose(
        version: 'v1',
        legacyGlibcVersion: 'v0',
        toolchainBase: r'$HOME/x',
        strategies: const [_FakeBootstrap()],
      );
      expect(script, contains('FAKE_BOOTSTRAP'));
      expect(script, isNot(contains('pkg install -y nodejs')));
      expect(script, isNot(contains('nodejs.org/dist/')));
    });
  });

  group('TermuxRemoteDetect', () {
    test('probe output parser', () {
      expect(TermuxRemoteDetect.isTermuxFromProbeOutput('TERMUX=1\n'), isTrue);
      expect(TermuxRemoteDetect.isTermuxFromProbeOutput('TERMUX=0\n'), isFalse);
    });
  });
}

final class _FakeBootstrap implements UnixNodeBootstrapStrategy {
  const _FakeBootstrap();

  @override
  String buildScript() => 'echo FAKE_BOOTSTRAP\nexit 0\n';
}
