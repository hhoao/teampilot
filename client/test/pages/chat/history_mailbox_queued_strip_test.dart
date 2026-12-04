import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/pages/chat/history_mailbox_queued_strip.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';

Widget _host(Widget child) => MaterialApp(
  theme: ThemeData(useMaterial3: true),
  home: Scaffold(body: child),
);

SendTransaction _mail(String id, String text) => SendTransaction(
  id: id,
  intent: SendIntent(
    workspaceId: 'ws-1',
    sessionId: 's-1',
    memberId: 'm-1',
    text: text,
    origin: SendOrigin.history,
    channelHint: SendChannelKind.mailbox,
  ),
  channel: SendChannelKind.mailbox,
  phase: SendPhase.accepted,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

void main() {
  testWidgets('renders nothing for an empty list', (tester) async {
    await tester.pumpWidget(
      _host(HistoryMailboxQueuedStrip(mails: const [], onDismiss: (_) {})),
    );

    expect(find.byKey(kSessionHistoryMailboxQueuedStripKey), findsNothing);
  });

  testWidgets('renders every accepted mailbox text', (tester) async {
    await tester.pumpWidget(
      _host(
        HistoryMailboxQueuedStrip(
          mails: [_mail('mail-1', '继续'), _mail('mail-2', 'second')],
          onDismiss: (_) {},
        ),
      ),
    );

    expect(find.byKey(kSessionHistoryMailboxQueuedStripKey), findsOneWidget);
    expect(find.text('继续'), findsOneWidget);
    expect(find.text('second'), findsOneWidget);
  });

  testWidgets('dismiss reports the transaction id', (tester) async {
    final dismissed = <String>[];
    await tester.pumpWidget(
      _host(
        HistoryMailboxQueuedStrip(
          mails: [_mail('mail-1', 'first'), _mail('mail-2', 'second')],
          onDismiss: dismissed.add,
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.close).at(1));
    await tester.pump();

    expect(dismissed, ['mail-2']);
  });
}
