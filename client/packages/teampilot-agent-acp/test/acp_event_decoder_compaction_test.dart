import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('native compaction update maps status and retained summary', () {
    final completed = decodeAcpSessionUpdate(
      _notification(
        acpd.CompactionUpdateSession(
          compactionId: 'cmp-1',
          status: acpd.CompactionStatus.completed,
          summary: const [acpd.TextContentBlock(text: 'retained history')],
        ),
      ),
    ).single.payload;

    expect(
      completed,
      const CompactionUpdated(
        compactionId: 'cmp-1',
        status: CompactionStatus.completed,
        summary: 'retained history',
      ),
    );

    final failed = decodeAcpSessionUpdate(
      _notification(
        acpd.CompactionUpdateSession(
          compactionId: 'cmp-2',
          status: acpd.CompactionStatus.failed,
          error: 'model unavailable',
        ),
      ),
    ).single.payload;

    expect(
      failed,
      const CompactionUpdated(
        compactionId: 'cmp-2',
        status: CompactionStatus.failed,
        error: 'model unavailable',
      ),
    );
  });

  test('native summary chunks stay separate from reply text', () {
    final event = decodeAcpSessionUpdate(
      _notification(
        acpd.CompactionSummaryChunkSession(
          compactionId: 'cmp-1',
          content: const acpd.TextContentBlock(text: 'part'),
        ),
      ),
    ).single.payload;

    expect(
      event,
      const CompactionSummaryDelta(compactionId: 'cmp-1', text: 'part'),
    );
  });

  test('legacy isCompactInternal frames become compaction events', () {
    final started = decodeAcpSessionUpdate(
      _notification(
        acpd.AgentMessageChunk(
          chunk: acpd.ContentChunk(
            content: const acpd.TextContentBlock(
              text: '<conversation_history_summary><summary>',
            ),
            messageId: 'compact-maxtoken-1',
            meta: const {'codebuddy.ai/isCompactInternal': true},
          ),
        ),
      ),
    ).single.payload;

    expect(
      started,
      const CompactionUpdated(
        compactionId: 'compact-maxtoken-1',
        status: CompactionStatus.inProgress,
        summary: '',
      ),
    );

    final completed = decodeAcpSessionUpdate(
      _notification(
        acpd.AgentMessageChunk(
          chunk: acpd.ContentChunk(
            content: const acpd.TextContentBlock(
              text: '<conversation_history_summary><summary>Summary body'
                  '</summary></conversation_history_summary>',
            ),
            messageId: 'compact-maxtoken-1',
            meta: const {'codebuddy.ai/isCompactInternal': true},
          ),
        ),
      ),
    ).single.payload;

    expect(
      completed,
      const CompactionUpdated(
        compactionId: 'compact-maxtoken-1',
        status: CompactionStatus.completed,
        summary: 'Summary body',
      ),
    );
  });

  test('wrapped summary replays without vendor metadata', () {
    final event = decodeAcpSessionUpdate(
      _notification(
        acpd.AgentMessageChunk(
          chunk: acpd.ContentChunk(
            content: const acpd.TextContentBlock(
              text: '<conversation_history_summary><summary>replayed'
                  '</summary></conversation_history_summary>',
            ),
          ),
        ),
      ),
    ).single.payload;

    expect(
      event,
      const CompactionUpdated(
        compactionId: 'codebuddy-compact',
        status: CompactionStatus.completed,
        summary: 'replayed',
      ),
    );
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
