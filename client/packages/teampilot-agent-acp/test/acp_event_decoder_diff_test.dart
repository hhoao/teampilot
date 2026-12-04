import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('tools', () {
    test('diff content is carried beside the display text', () {
      final event = decodeAcpSessionUpdate(
        _notification(
          acpd.ToolCallUpdateSession(
            toolCall: const acpd.ToolCall(
              toolCallId: 'edit-1',
              title: 'Edit a.txt',
              kind: acpd.ToolKind.edit,
              status: acpd.ToolCallStatus.completed,
              content: [
                acpd.ToolCallDiff(
                  path: '/w/a.txt',
                  oldText: 'one\ntwo',
                  newText: 'one\nTWO',
                ),
              ],
            ),
          ),
        ),
      ).single;

      final tool = (event.payload as ToolStarted).tool;
      expect(tool.diffs, const [
        ToolDiffSnapshot(
          path: '/w/a.txt',
          oldText: 'one\ntwo',
          newText: 'one\nTWO',
        ),
      ]);
    });

    test('a status-only patch keeps the previous diffs', () {
      const previous = ToolCallSnapshot(
        id: 'edit-1',
        name: 'edit',
        status: ToolCallStatus.running,
        diffs: [ToolDiffSnapshot(path: '/w/a.txt', newText: 'x')],
      );

      final merged = mergeAcpToolCallUpdate(
        const acpd.ToolCallUpdate(
          toolCallId: 'edit-1',
          status: acpd.ToolCallStatus.completed,
        ),
        previous: previous,
      );

      expect(merged.diffs, previous.diffs);
    });

    test('a completion frame that first supplies a diff surfaces it', () {
      const previous = ToolCallSnapshot(
        id: 'edit-1',
        name: 'edit',
        status: ToolCallStatus.running,
      );

      final event = decodeAcpSessionUpdate(
        _notification(
          acpd.ToolCallStatusUpdate(
            update: const acpd.ToolCallUpdate(
              toolCallId: 'edit-1',
              status: acpd.ToolCallStatus.completed,
              content: [
                acpd.ToolCallDiff(
                  path: '/w/a.txt',
                  oldText: 'one\ntwo',
                  newText: 'one\nTWO',
                ),
              ],
            ),
          ),
        ),
        previousTool: previous,
      ).single;

      expect(event.payload, isA<ToolCompleted>());
      expect((event.payload as ToolCompleted).snapshot?.diffs, const [
        ToolDiffSnapshot(
          path: '/w/a.txt',
          oldText: 'one\ntwo',
          newText: 'one\nTWO',
        ),
      ]);
    });

    test('diff-only content does not duplicate the new text in outputText', () {
      final event = decodeAcpSessionUpdate(
        _notification(
          acpd.ToolCallUpdateSession(
            toolCall: const acpd.ToolCall(
              toolCallId: 'edit-1',
              title: 'Edit a.txt',
              kind: acpd.ToolKind.edit,
              status: acpd.ToolCallStatus.inProgress,
              content: [
                acpd.ToolCallDiff(
                  path: '/w/a.txt',
                  oldText: 'one\ntwo',
                  newText: 'one\nTWO',
                ),
              ],
            ),
          ),
        ),
      ).single;

      final tool = (event.payload as ToolStarted).tool;
      expect(tool.diffs, hasLength(1));
      // The diff carries the text; outputText must not store it again.
      expect(tool.outputText, isNull);
    });

    test('a text block beside a diff keeps only the text', () {
      final event = decodeAcpSessionUpdate(
        _notification(
          acpd.ToolCallUpdateSession(
            toolCall: const acpd.ToolCall(
              toolCallId: 'edit-1',
              title: 'Edit a.txt',
              kind: acpd.ToolKind.edit,
              status: acpd.ToolCallStatus.completed,
              content: [
                acpd.ToolCallContentBlock(
                  content: acpd.TextContentBlock(text: 'applied'),
                ),
                acpd.ToolCallDiff(
                  path: '/w/a.txt',
                  oldText: 'one\ntwo',
                  newText: 'one\nTWO',
                ),
              ],
            ),
          ),
        ),
      ).single;

      final tool = (event.payload as ToolStarted).tool;
      expect(tool.outputText, 'applied');
      expect(tool.diffs, hasLength(1));
    });
  });
}

acpd.SessionUpdateNotification _notification(
  acpd.SessionUpdate update, {
  Map<String, Object?> notificationMeta = const {},
}) => acpd.SessionUpdateNotification(
  sessionId: 'session-1',
  update: update,
  meta: notificationMeta,
);
