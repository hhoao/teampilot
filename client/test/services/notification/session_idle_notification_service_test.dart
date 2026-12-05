import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/services/notification/desktop_system_notifier.dart';
import 'package:teampilot/services/notification/notification_recorder.dart';
import 'package:teampilot/services/notification/session_idle_notification_service.dart';
import 'package:shared_ui/shared_ui.dart';

class _RecordingNotifier implements NotificationRecorder {
  final titles = <String>[];
  final messages = <String>[];
  final payloads = <String>[];
  final variants = <TpToastVariant>[];

  @override
  void record({
    required String message,
    required TpToastVariant variant,
    String title = '',
    String payload = '',
  }) {
    titles.add(title);
    messages.add(message);
    payloads.add(payload);
    variants.add(variant);
  }
}

typedef _Shown = ({
  String title,
  String body,
  String? subtitle,
  String? payload,
});

void main() {
  test('notifySessionsBecameIdle records and shows OS notification', () async {
    final recorder = _RecordingNotifier();
    final shown = <_Shown>[];
    final service = SessionIdleNotificationService(
      recorder: recorder,
      desktopNotifier: DesktopSystemNotifier(
        isAppFocused: () async => false,
        show: ({required title, required body, subtitle, payload}) async =>
            shown.add((
              title: title,
              body: body,
              subtitle: subtitle,
              payload: payload,
            )),
      ),
    );

    await service.notifySessionsBecameIdle(
      sessionIds: {'s1'},
      sessions: [
        AppSession(
          sessionId: 's1',
          workspaceId: 'w1',
          display: 'Fix login bug',
          createdAt: 0,
        ),
      ],
      openTabSessionIds: const {'s1'},
      l10n: lookupAppLocalizations(const Locale('en')),
      notificationSubtitle: 'Ready for your next message',
      notificationBadge: 'Agent ready',
      activeSessionId: 'other',
    );

    expect(recorder.titles, ['Fix login bug']);
    expect(recorder.messages, ['Ready for your next message']);
    expect(recorder.payloads, ['/home-v2/workspace/w1?session=s1']);
    expect(recorder.variants, [TpToastVariant.success]);
    expect(shown, [
      (
        title: 'Fix login bug',
        body: 'Ready for your next message',
        subtitle: 'Agent ready',
        payload: '/home-v2/workspace/w1?session=s1',
      ),
    ]);
  });

  test(
    'notifySessionsBecameIdle skips center and OS notify for focused active tab',
    () async {
      final recorder = _RecordingNotifier();
      final shown = <_Shown>[];
      final service = SessionIdleNotificationService(
        recorder: recorder,
        desktopNotifier: DesktopSystemNotifier(
          isAppFocused: () async => true,
          show: ({required title, required body, subtitle, payload}) async =>
              shown.add((
                title: title,
                body: body,
                subtitle: subtitle,
                payload: payload,
              )),
        ),
      );

      await service.notifySessionsBecameIdle(
        sessionIds: {'s1'},
        sessions: [
          AppSession(sessionId: 's1', workspaceId: 'w1', createdAt: 0),
        ],
        openTabSessionIds: const {'s1'},
        l10n: lookupAppLocalizations(const Locale('en')),
        notificationSubtitle: 'Ready for your next message',
        notificationBadge: 'Agent ready',
        activeSessionId: 's1',
      );

      expect(recorder.messages, isEmpty);
      expect(shown, isEmpty);
    },
  );

  test(
    'notifySessionsBecameIdle still notifies when focused on another session',
    () async {
      final recorder = _RecordingNotifier();
      final shown = <_Shown>[];
      final service = SessionIdleNotificationService(
        recorder: recorder,
        desktopNotifier: DesktopSystemNotifier(
          isAppFocused: () async => true,
          show: ({required title, required body, subtitle, payload}) async =>
              shown.add((
                title: title,
                body: body,
                subtitle: subtitle,
                payload: payload,
              )),
        ),
      );

      await service.notifySessionsBecameIdle(
        sessionIds: {'s1'},
        sessions: [
          AppSession(
            sessionId: 's1',
            workspaceId: 'w1',
            display: 'Background session',
            createdAt: 0,
          ),
        ],
        openTabSessionIds: const {'s1'},
        l10n: lookupAppLocalizations(const Locale('en')),
        notificationSubtitle: 'Ready for your next message',
        notificationBadge: 'Agent ready',
        activeSessionId: 'other',
      );

      expect(recorder.titles, ['Background session']);
      expect(shown, hasLength(1));
      expect(shown.single.payload, '/home-v2/workspace/w1?session=s1');
    },
  );

  test(
    'notifySessionsBecameIdle skips OS notification when disabled',
    () async {
      final recorder = _RecordingNotifier();
      final shown = <_Shown>[];
      final service = SessionIdleNotificationService(
        recorder: recorder,
        desktopNotifier: DesktopSystemNotifier(
          isAppFocused: () async => false,
          show: ({required title, required body, subtitle, payload}) async =>
              shown.add((
                title: title,
                body: body,
                subtitle: subtitle,
                payload: payload,
              )),
        ),
      );

      await service.notifySessionsBecameIdle(
        sessionIds: {'s1'},
        sessions: [
          AppSession(
            sessionId: 's1',
            workspaceId: 'w1',
            display: 'Fix login bug',
            createdAt: 0,
          ),
        ],
        openTabSessionIds: const {'s1'},
        l10n: lookupAppLocalizations(const Locale('en')),
        notificationSubtitle: 'Ready for your next message',
        notificationBadge: 'Agent ready',
        systemNotificationEnabled: false,
      );

      expect(recorder.titles, ['Fix login bug']);
      expect(recorder.messages, ['Ready for your next message']);
      expect(shown, isEmpty);
    },
  );

  test('notifySessionsBecameIdle ignores closed sessions', () async {
    final recorder = _RecordingNotifier();
    final service = SessionIdleNotificationService(
      recorder: recorder,
      desktopNotifier: DesktopSystemNotifier(
        isAppFocused: () async => false,
        show: ({required title, required body, subtitle, payload}) async {},
      ),
    );

    await service.notifySessionsBecameIdle(
      sessionIds: {'gone'},
      sessions: const [],
      openTabSessionIds: const {'gone'},
      l10n: lookupAppLocalizations(const Locale('en')),
      notificationSubtitle: 'Ready',
      notificationBadge: 'Agent ready',
    );

    expect(recorder.messages, isEmpty);
  });

  test(
    'notifyRemoteSessionIdle records and shows the OS notification',
    () async {
      final recorder = _RecordingNotifier();
      final shown = <_Shown>[];
      final service = SessionIdleNotificationService(
        recorder: recorder,
        desktopNotifier: DesktopSystemNotifier(
          isAppFocused: () async => false,
          show: ({required title, required body, subtitle, payload}) async =>
              shown.add((
                title: title,
                body: body,
                subtitle: subtitle,
                payload: payload,
              )),
        ),
      );

      await service.notifyRemoteSessionIdle(
        title: 'Remote session',
        message: 'Ready for your next message',
        badge: 'Agent ready',
        payload: '/home-v2/workspace/w1?session=s1',
      );

      expect(recorder.titles, ['Remote session']);
      expect(recorder.messages, ['Ready for your next message']);
      expect(recorder.payloads, ['/home-v2/workspace/w1?session=s1']);
      expect(shown, [
        (
          title: 'Remote session',
          body: 'Ready for your next message',
          subtitle: 'Agent ready',
          payload: '/home-v2/workspace/w1?session=s1',
        ),
      ]);
    },
  );

  test(
    'notifyRemoteSessionIdle records but skips the OS notification when disabled',
    () async {
      final recorder = _RecordingNotifier();
      final shown = <_Shown>[];
      final service = SessionIdleNotificationService(
        recorder: recorder,
        desktopNotifier: DesktopSystemNotifier(
          isAppFocused: () async => false,
          show: ({required title, required body, subtitle, payload}) async =>
              shown.add((
                title: title,
                body: body,
                subtitle: subtitle,
                payload: payload,
              )),
        ),
      );

      await service.notifyRemoteSessionIdle(
        title: 'Remote session',
        message: 'Ready',
        badge: 'Agent ready',
        payload: '/p',
        systemNotificationEnabled: false,
      );

      expect(recorder.titles, ['Remote session']);
      expect(shown, isEmpty);
    },
  );

  test(
    'notifyRemoteSessionIdle records but skips the OS notification when focused on the session',
    () async {
      final recorder = _RecordingNotifier();
      final shown = <_Shown>[];
      final service = SessionIdleNotificationService(
        recorder: recorder,
        desktopNotifier: DesktopSystemNotifier(
          isAppFocused: () async => true,
          show: ({required title, required body, subtitle, payload}) async =>
              shown.add((
                title: title,
                body: body,
                subtitle: subtitle,
                payload: payload,
              )),
        ),
      );

      await service.notifyRemoteSessionIdle(
        title: 'Remote session',
        message: 'Ready',
        badge: 'Agent ready',
        payload: '/p',
        isViewingSession: true,
      );

      expect(recorder.titles, ['Remote session']);
      expect(shown, isEmpty);
    },
  );

  test(
    'notifyRemoteSessionIdle shows the OS notification when focused elsewhere',
    () async {
      final recorder = _RecordingNotifier();
      final shown = <_Shown>[];
      final service = SessionIdleNotificationService(
        recorder: recorder,
        desktopNotifier: DesktopSystemNotifier(
          isAppFocused: () async => true,
          show: ({required title, required body, subtitle, payload}) async =>
              shown.add((
                title: title,
                body: body,
                subtitle: subtitle,
                payload: payload,
              )),
        ),
      );

      await service.notifyRemoteSessionIdle(
        title: 'Remote session',
        message: 'Ready',
        badge: 'Agent ready',
        payload: '/p',
      );

      expect(recorder.titles, ['Remote session']);
      expect(shown, [
        (
          title: 'Remote session',
          body: 'Ready',
          subtitle: 'Agent ready',
          payload: '/p',
        ),
      ]);
    },
  );

  test('notifyRemoteSessionIdle swallows OS notification failures', () async {
    final recorder = _RecordingNotifier();
    final service = SessionIdleNotificationService(
      recorder: recorder,
      desktopNotifier: DesktopSystemNotifier(
        isAppFocused: () async => false,
        show: ({required title, required body, subtitle, payload}) async =>
            throw StateError('no permission'),
      ),
    );

    await service.notifyRemoteSessionIdle(
      title: 'Remote session',
      message: 'Ready',
      badge: 'Agent ready',
      payload: '/p',
    );

    expect(recorder.titles, ['Remote session']);
  });

  test(
    'notifySessionsBecameIdle skips sessions whose tab is no longer open',
    () async {
      final recorder = _RecordingNotifier();
      final shown = <_Shown>[];
      final service = SessionIdleNotificationService(
        recorder: recorder,
        desktopNotifier: DesktopSystemNotifier(
          isAppFocused: () async => false,
          show: ({required title, required body, subtitle, payload}) async =>
              shown.add((
                title: title,
                body: body,
                subtitle: subtitle,
                payload: payload,
              )),
        ),
      );

      await service.notifySessionsBecameIdle(
        sessionIds: {'s1'},
        sessions: [
          AppSession(
            sessionId: 's1',
            workspaceId: 'w1',
            display: 'Still on disk',
            createdAt: 0,
          ),
        ],
        openTabSessionIds: const {},
        l10n: lookupAppLocalizations(const Locale('en')),
        notificationSubtitle: 'Ready for your next message',
        notificationBadge: 'Agent ready',
        activeSessionId: 'other',
      );

      expect(recorder.messages, isEmpty);
      expect(shown, isEmpty);
    },
  );
}
