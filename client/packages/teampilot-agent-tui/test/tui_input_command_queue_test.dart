import 'dart:typed_data';

import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

void main() {
  test('confirmation before queued CR execution drops that CR', () async {
    final writes = <Uint8List>[];
    var confirmed = false;
    final queue = TuiInputCommandQueue(write: writes.add);

    await queue.enqueue(
      TuiInputCommand.bytes(
        Uint8List.fromList('paste'.codeUnits),
        canExecute: () => true,
      ),
    );
    final queuedCr = queue.enqueue(
      TuiInputCommand.bytes(
        Uint8List.fromList([13]),
        canExecute: () => !confirmed,
      ),
    );
    confirmed = true;

    expect(await queuedCr, TuiInputCommandResult.dropped);
    expect(writes, [Uint8List.fromList('paste'.codeUnits)]);
  });
}
