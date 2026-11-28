import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/launch/connect/chat_session_shell_factory.dart';
import 'package:teampilot/services/chat/session/chat_tab_store.dart';
import 'package:teampilot/services/chat/runtime/tab_member_coordination_factory.dart';
import 'package:teampilot/services/chat/runtime/pty/tab_member_pty_delivery.dart';
import 'package:teampilot/services/chat/runtime/pty/member_pty_inject_service.dart';
import '../../support/in_memory_filesystem.dart';

({TabMemberPtyDelivery delivery, MemberPtyInjectService ptyInject}) _delivery({
  void Function(String sessionId)? onUserActivity,
  MemberPtyInjectService? ptyInject,
}) {
  final tabStore = ChatTabStore(storage: fakeHomeStorage());
  final inject = ptyInject ?? MemberPtyInjectService();
  return (
    delivery: TabMemberPtyDelivery(
      tabStore: tabStore,
      shellFactory: ChatSessionShellFactory(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'unused',
      ),
      globalPresets: () => const [],
      activeTeam: () => null,
      isClosed: () => false,
      coordinationFactory: TabMemberCoordinationFactory(
        tabStore: tabStore,
        globalPresets: () => const [],
        activeTeam: () => null,
      ),
      ptyInject: inject,
      onUserActivity: onUserActivity,
    ),
    ptyInject: inject,
  );
}

void main() {
  test('abortMemberInject clears abort flag when inject is idle', () {
    final ptyInject = MemberPtyInjectService();
    final delivery = _delivery(ptyInject: ptyInject).delivery;

    delivery.abortMemberInject('s1', 'm1');

    expect(ptyInject.isAbortRequested('s1', 'm1'), isFalse);
  });

  test('deliverUserCommandToMember reports user activity for inject', () async {
    final activity = <String>[];
    final delivery = _delivery(onUserActivity: activity.add).delivery;

    await delivery.deliverUserCommandToMember(
      'sess-1',
      'member-1',
      '  continue  ',
      directToPty: true,
    );

    expect(activity, ['sess-1']);
  });

  test(
    'deliverUserCommandToMember reports user activity for mailbox',
    () async {
      final activity = <String>[];
      final delivery = _delivery(onUserActivity: activity.add).delivery;

      await delivery.deliverUserCommandToMember(
        'sess-1',
        'member-1',
        'hello',
        directToPty: false,
      );

      expect(activity, ['sess-1']);
    },
  );

  test('deliverUserCommandToMember skips blank inject', () async {
    final activity = <String>[];
    final delivery = _delivery(onUserActivity: activity.add).delivery;

    await delivery.deliverUserCommandToMember(
      'sess-1',
      'member-1',
      '   ',
      directToPty: true,
    );

    expect(activity, isEmpty);
  });
}
