import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('in memory byte channel separates stdout stderr and exit', () async {
    final channel = InMemoryByteChannel();

    // Subscribe before emitting: broadcast controllers do not buffer events.
    final stdout = channel.input.first;
    final stderr = channel.stderr.first;

    channel.emitStdout(Uint8List.fromList([1, 2]));
    channel.emitStderr(Uint8List.fromList([3]));
    channel.write(Uint8List.fromList([4]));

    expect(await stdout, [1, 2]);
    expect(await stderr, [3]);
    expect(channel.written, [
      Uint8List.fromList([4]),
    ]);

    channel.finish(7);
    expect(await channel.exitCode, 7);
  });

  test('spawn plan is immutable', () {
    final spec = SpawnPlan(
      executable: 'fake',
      arguments: ['--acp'],
      environment: {'A': 'B'},
      workingDirectory: '/work',
      channelRequirements: const ChannelRequirements(
        requiresPty: false,
        supportsInput: true,
        supportsOutput: true,
        supportsError: true,
      ),
    );

    expect(spec.executable, 'fake');
    expect(spec.arguments, ['--acp']);
    expect(spec.environment, {'A': 'B'});
    expect(spec.workingDirectory, '/work');
    expect(spec.channelRequirements.requiresPty, isFalse);
    expect(spec.channelRequirements.supportsInput, isTrue);
    expect(spec.channelRequirements.supportsOutput, isTrue);
    expect(spec.channelRequirements.supportsError, isTrue);
  });
}
