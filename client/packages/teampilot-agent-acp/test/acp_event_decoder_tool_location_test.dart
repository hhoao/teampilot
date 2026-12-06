import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('tool kind and locations', () {
    test('a started read carries its kind and every location', () {
      final event = decodeAcpSessionUpdate(
        _notification(
          acpd.ToolCallUpdateSession(
            toolCall: const acpd.ToolCall(
              toolCallId: 'read-1',
              title: 'Read a.txt',
              kind: acpd.ToolKind.read,
              status: acpd.ToolCallStatus.inProgress,
              locations: [
                acpd.ToolCallLocation(path: '/w/a.txt', line: 42),
                acpd.ToolCallLocation(path: '/w/b.txt'),
              ],
            ),
          ),
        ),
      ).single;

      final tool = (event.payload as ToolStarted).tool;
      expect(tool.kind, ToolCallKind.read);
      expect(tool.locations, const [
        ToolLocationSnapshot(path: '/w/a.txt', line: 42),
        ToolLocationSnapshot(path: '/w/b.txt'),
      ]);
    });

    test('a status-only patch keeps the previous kind and locations', () {
      const previous = ToolCallSnapshot(
        id: 'read-1',
        name: 'read',
        status: ToolCallStatus.running,
        kind: ToolCallKind.search,
        locations: [ToolLocationSnapshot(path: '/w/a.txt', line: 7)],
      );

      final merged = mergeAcpToolCallUpdate(
        const acpd.ToolCallUpdate(
          toolCallId: 'read-1',
          status: acpd.ToolCallStatus.completed,
        ),
        previous: previous,
      );

      expect(merged.kind, ToolCallKind.search);
      expect(merged.locations, previous.locations);
    });

    test('an update replaces the locations it reports', () {
      const previous = ToolCallSnapshot(
        id: 'grep-1',
        name: 'search',
        status: ToolCallStatus.running,
        kind: ToolCallKind.search,
        locations: [ToolLocationSnapshot(path: '/w/a.txt', line: 1)],
      );

      final merged = mergeAcpToolCallUpdate(
        const acpd.ToolCallUpdate(
          toolCallId: 'grep-1',
          locations: [acpd.ToolCallLocation(path: '/w/b.txt', line: 9)],
        ),
        previous: previous,
      );

      expect(merged.locations, const [
        ToolLocationSnapshot(path: '/w/b.txt', line: 9),
      ]);
    });

    test('a location without a path is dropped', () {
      final event = decodeAcpSessionUpdate(
        _notification(
          acpd.ToolCallUpdateSession(
            toolCall: const acpd.ToolCall(
              toolCallId: 'read-1',
              title: 'Read',
              kind: acpd.ToolKind.read,
              locations: [acpd.ToolCallLocation(path: '  ')],
            ),
          ),
        ),
      ).single;

      expect((event.payload as ToolStarted).tool.locations, isEmpty);
    });

    test('a completion that first reports locations surfaces a snapshot', () {
      const previous = ToolCallSnapshot(
        id: 'read-1',
        name: 'read',
        status: ToolCallStatus.running,
      );

      final event = decodeAcpSessionUpdate(
        _notification(
          acpd.ToolCallStatusUpdate(
            update: const acpd.ToolCallUpdate(
              toolCallId: 'read-1',
              status: acpd.ToolCallStatus.completed,
              locations: [acpd.ToolCallLocation(path: '/w/a.txt', line: 3)],
            ),
          ),
        ),
        previousTool: previous,
      ).single;

      final completed = event.payload as ToolCompleted;
      expect(completed.snapshot?.locations, const [
        ToolLocationSnapshot(path: '/w/a.txt', line: 3),
      ]);
    });
  });
}

acpd.SessionUpdateNotification _notification(acpd.SessionUpdate update) =>
    acpd.SessionUpdateNotification(sessionId: 'session-1', update: update);
