import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/pages/chat/session_history_live_chrome.dart';
import 'package:teampilot/pages/chat/session_history_thread.dart';
import 'package:teampilot/services/chat/rewind/seat_branches.dart';
import 'package:teampilot/services/chat/send/send_state.dart';

/// Mounts the real transcript with production widgets and fake data.
///
/// Tickers are disabled so the running footer spinner does not add per-frame
/// work. `liveChrome` still drives `liveTurn`, so streaming throttling and
/// chain auto-expand behave as they do in production.
class ChatBenchHarness extends StatelessWidget {
  const ChatBenchHarness({
    required this.runtime,
    this.liveChrome = SessionHistoryLiveChrome.none,
    this.width = 600,
    this.height = 400,
    super.key,
  });

  final AiThreadRuntime runtime;
  final SessionHistoryLiveChrome liveChrome;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: appLocalizationsSupportedLocales,
      locale: const Locale('en'),
      theme: ThemeData(
        extensions: [AiMessageTheme.test(cotExpandLatestOnOpen: true)],
      ),
      home: Scaffold(
        body: TickerMode(
          enabled: false,
          child: SizedBox(
            width: width,
            height: height,
            child: SessionHistoryThread(
              runtime: runtime,
              hasOlder: false,
              isLoadingOlder: false,
              liveChrome: liveChrome,
              branches: const SeatBranches.empty(),
              sends: const SendState(),
            ),
          ),
        ),
      ),
    );
  }
}
