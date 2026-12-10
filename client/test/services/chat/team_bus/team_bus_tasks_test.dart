import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/chat/team_bus/agent_node.dart';
import 'package:teampilot/services/chat/team_bus/idle_notification.dart';
import 'package:teampilot/services/chat/team_bus/tasks/task_queue.dart';
import 'package:teampilot/services/chat/team_bus/tasks/team_task.dart';
import 'package:teampilot/services/chat/team_bus/team_bus.dart';
import 'package:teampilot/services/chat/team_bus/team_message.dart';

import 'support/fake_member_launcher.dart';

TeamBus _busWithQueue(FakeMemberLauncher launcher) =>
    TeamBus(launcher: launcher, taskQueue: TaskQueue());

AgentNode _runningWorker(String id) => AgentNode.test(
  memberId: id,
  lifecycle: MemberLifecycle.running,
  activity: MemberActivity.active,
);

AgentNode _declaredWorker(String id) => AgentNode.test(memberId: id);

AgentNode _parkedWorker(String id) => AgentNode.test(
  memberId: id,
  lifecycle: MemberLifecycle.running,
  activity: MemberActivity.turnDoneBusWait,
);

// Launched but never entered wait_for_message (no initial prompt kicked it off).
AgentNode _idleAtPromptWorker(String id) => AgentNode.test(
  memberId: id,
  lifecycle: MemberLifecycle.running,
  activity: MemberActivity.turnDoneReady,
);

void main() {
  test('a bus without a task queue exposes no work-queue surface', () {
    final bus = TeamBus(launcher: FakeMemberLauncher());
    expect(bus.hasTaskQueue, isFalse);
    expect(
      bus.addTasks('lead', [const TeamTaskDraft(title: 'a', brief: 'b')]),
      isEmpty,
    );
    expect(bus.listTasks(), isEmpty);
  });

  test('add_tasks then update flows through the bus', () {
    final bus = _busWithQueue(FakeMemberLauncher());
    final created = bus.addTasks('lead', [
      const TeamTaskDraft(title: 'a', brief: 'do a'),
    ]);
    expect(created.single.title, 'a');

    final claimed = bus.claimNextTask('w1');
    expect(claimed!.assignee, 'w1');

    expect(bus.updateTask(claimed.id, TaskStatus.done, byMember: 'w1'), isTrue);
    expect(bus.listTasks(status: TaskStatus.done).single.id, claimed.id);
  });

  test('receiveWork auto-claims a queued task for a parked worker', () {
    fakeAsync((async) {
      final bus = _busWithQueue(FakeMemberLauncher());
      bus.declareMember(_runningWorker('w1'));

      WorkBatch? got;
      bus.receiveWork('w1').then((b) => got = b);
      async.flushMicrotasks();
      expect(got, isNull); // parked: no messages, no tasks

      // Enqueue — the parked worker should be woken and handed the task.
      bus.addTasks('lead', [const TeamTaskDraft(title: 'a', brief: 'do a')]);
      async.flushMicrotasks();

      expect(got, isA<TaskWork>());
      expect((got! as TaskWork).task.title, 'a');
      expect((got! as TaskWork).task.assignee, 'w1');
    });
  });

  test('receiveWork prefers pending messages over a queued task', () {
    fakeAsync((async) {
      final bus = _busWithQueue(FakeMemberLauncher());
      final worker = _runningWorker('w1');
      bus.declareMember(worker);

      // Both a message and a task are available; messages win.
      worker.inbox.deliver(
        TeamMessage(id: 'm1', from: 'lead', to: 'w1', content: 'hi'),
      );
      bus.addTasks('lead', [const TeamTaskDraft(title: 'a', brief: 'do a')]);

      WorkBatch? got;
      bus.receiveWork('w1').then((b) => got = b);
      async.flushMicrotasks();

      expect(got, isA<MessageWork>());
      expect((got! as MessageWork).messages.single.content, 'hi');
      // task remains claimable for the next call
      expect(bus.listTasks(status: TaskStatus.pending).single.title, 'a');
    });
  });

  test('the team lead never auto-claims tasks', () {
    fakeAsync((async) {
      final bus = _busWithQueue(FakeMemberLauncher());
      bus.declareMember(
        AgentNode.test(
          memberId: 'lead',
          lifecycle: MemberLifecycle.running,
          activity: MemberActivity.active,
          isTeamLead: true,
        ),
      );

      WorkBatch? got;
      bus.receiveWork('lead').then((b) => got = b);
      async.flushMicrotasks();

      bus.addTasks('lead', [const TeamTaskDraft(title: 'a', brief: 'do a')]);
      async.flushMicrotasks();

      expect(got, isNull); // lead stays parked; task untouched
      expect(bus.listTasks(status: TaskStatus.pending).single.title, 'a');
    });
  });

  test('add_tasks materializes a declared worker so it can come online', () {
    fakeAsync((async) {
      final launcher = FakeMemberLauncher();
      final bus = _busWithQueue(launcher);
      bus.declareMember(_declaredWorker('w1'));

      bus.addTasks('lead', [const TeamTaskDraft(title: 'a', brief: 'do a')]);
      async.flushMicrotasks();

      // Declared worker is brought online (PTY launch) so it can wait_for_message
      // and claim — without this, the task would sit unclaimed (the bug).
      expect(launcher.materialized.single.memberId, 'w1');
    });
  });

  test('add_tasks doorbells a running idle-at-prompt worker to claim', () {
    fakeAsync((async) {
      final launcher = FakeMemberLauncher();
      final bus = _busWithQueue(launcher);
      // Worker launched eagerly but never entered wait_for_message → stuck at
      // prompt. queue._wake can't reach it; only a doorbell kicks it to claim.
      bus.declareMember(_idleAtPromptWorker('w1'));

      bus.addTasks('lead', [const TeamTaskDraft(title: 'a', brief: 'do a')]);
      async.flushMicrotasks();

      expect(launcher.materialized, isEmpty); // already running, no cold start
      expect(launcher.woken.single.memberId, 'w1');
      expect(launcher.woken.single.notice, TeamBus.taskDoorbellNotice);
    });
  });

  test('read-loop teams doorbell with list_tasks + claim_task', () {
    fakeAsync((async) {
      final launcher = FakeMemberLauncher();
      final bus = TeamBus(
        launcher: launcher,
        taskQueue: TaskQueue(),
        memberLoopMode: MemberLoopMode.read,
      );
      bus.declareMember(_idleAtPromptWorker('w1'));

      bus.addTasks('lead', [const TeamTaskDraft(title: 'a', brief: 'do a')]);
      async.flushMicrotasks();

      final notice = launcher.woken.single.notice;
      expect(notice, contains('claim_task'));
      expect(notice, isNot(contains('wait_for_message')));
    });
  });

  test('read-loop worker stop announces idle to the lead', () {
    final bus = TeamBus(
      launcher: FakeMemberLauncher(),
      memberLoopMode: MemberLoopMode.read,
    );
    bus.declareMember(
      AgentNode.test(
        memberId: 'lead',
        isTeamLead: true,
        lifecycle: MemberLifecycle.running,
        activity: MemberActivity.active,
      ),
    );
    bus.declareMember(_runningWorker('w1'));

    bus.onMemberIdle('w1');

    expect(bus.member('lead')!.inbox.unreadCount, 1);
  });

  test(
    'add_tasks prefers doorbelling a running worker over cold-starting one',
    () {
      fakeAsync((async) {
        final launcher = FakeMemberLauncher();
        final bus = _busWithQueue(launcher);
        bus.declareMember(_idleAtPromptWorker('running'));
        bus.declareMember(_declaredWorker('cold'));

        // One task, two idle workers → engage the cheap running one, not cold start.
        bus.addTasks('lead', [const TeamTaskDraft(title: 'a', brief: 'do a')]);
        async.flushMicrotasks();

        expect(launcher.woken.single.memberId, 'running');
        expect(launcher.materialized, isEmpty);
      });
    },
  );

  test('add_tasks never materializes the team lead', () {
    fakeAsync((async) {
      final launcher = FakeMemberLauncher();
      final bus = _busWithQueue(launcher);
      bus.declareMember(AgentNode.test(memberId: 'lead', isTeamLead: true));
      bus.declareMember(_declaredWorker('w1'));

      bus.addTasks('lead', [const TeamTaskDraft(title: 'a', brief: 'do a')]);
      async.flushMicrotasks();

      expect(launcher.materialized.map((m) => m.memberId), ['w1']);
    });
  });

  test('add_tasks caps materialization at the claimable task count', () {
    fakeAsync((async) {
      final launcher = FakeMemberLauncher();
      final bus = _busWithQueue(launcher);
      bus.declareMember(_declaredWorker('w1'));
      bus.declareMember(_declaredWorker('w2'));
      bus.declareMember(_declaredWorker('w3'));

      // One task → only one worker brought online; no over-provisioning.
      bus.addTasks('lead', [const TeamTaskDraft(title: 'a', brief: 'do a')]);
      async.flushMicrotasks();

      expect(launcher.materialized.length, 1);
    });
  });

  test('add_tasks skips materialization when a parked worker can claim', () {
    fakeAsync((async) {
      final launcher = FakeMemberLauncher();
      final bus = _busWithQueue(launcher);
      bus.declareMember(
        _parkedWorker('w1'),
      ); // already running, in wait_for_message
      bus.declareMember(_declaredWorker('w2'));

      // The parked worker is woken by the queue waiter and claims; the declared
      // worker needn't be launched (budget = claimable 1 − parked 1 = 0).
      bus.addTasks('lead', [const TeamTaskDraft(title: 'a', brief: 'do a')]);
      async.flushMicrotasks();

      expect(launcher.materialized, isEmpty);
    });
  });

  test(
    'receiveWork notifies the lead when a worker goes idle with no work',
    () {
      fakeAsync((async) {
        final bus = _busWithQueue(FakeMemberLauncher());
        final lead = AgentNode.test(
          memberId: 'lead',
          lifecycle: MemberLifecycle.running,
          activity: MemberActivity.active,
          isTeamLead: true,
        );
        bus.declareMember(lead);
        bus.declareMember(_runningWorker('w1'));

        // Worker waits with nothing to do → blocks → announces idle to the lead
        // (the Claude Code "transition to idle → notify leader" moment).
        bus.receiveWork('w1');
        async.flushMicrotasks();

        expect(lead.inbox.isEmpty, isFalse);
        final note = IdleNotification.parseTeamMessageContent(
          lead.inbox.peekAll().single.content,
        );
        expect(note, isNotNull);
        expect(note!.from, 'w1');
        expect(note.idleReason, IdleReason.available);
      });
    },
  );

  test('a worker that claims work does not announce idle', () {
    fakeAsync((async) {
      final bus = _busWithQueue(FakeMemberLauncher());
      final lead = AgentNode.test(
        memberId: 'lead',
        lifecycle: MemberLifecycle.running,
        activity: MemberActivity.active,
        isTeamLead: true,
      );
      bus.declareMember(lead);
      bus.declareMember(_runningWorker('w1'));
      bus.addTasks('lead', [const TeamTaskDraft(title: 'a', brief: 'do a')]);

      // Work is available → claims immediately, never blocks → no idle ping.
      WorkBatch? got;
      bus.receiveWork('w1').then((b) => got = b);
      async.flushMicrotasks();

      expect(got, isA<TaskWork>());
      expect(lead.inbox.isEmpty, isTrue);
    });
  });

  test(
    'add_tasks task doorbell marks at-prompt worker in-turn before inject',
    () {
      fakeAsync((async) {
        final launcher = FakeMemberLauncher();
        final bus = _busWithQueue(launcher);
        bus.declareMember(_idleAtPromptWorker('w1'));
        expect(bus.isMemberInTurn('w1'), isFalse);

        bus.addTasks('lead', [const TeamTaskDraft(title: 'a', brief: 'do a')]);
        async.flushMicrotasks();

        expect(bus.isMemberInTurn('w1'), isTrue);
        expect(launcher.woken.length, 1);
      });
    },
  );

  test(
    'reengageIdleWorkers re-rings a stranded task worker after the retry interval',
    () {
      fakeAsync((async) {
        var now = 0;
        final launcher = FakeMemberLauncher();
        final bus = TeamBus(
          launcher: launcher,
          taskQueue: TaskQueue(),
          clock: () => now,
        );
        bus.declareMember(_idleAtPromptWorker('w1'));

        bus.addTasks('lead', [const TeamTaskDraft(title: 'a', brief: 'do a')]);
        async.flushMicrotasks();
        expect(
          launcher.woken.length,
          1,
        ); // initial queue doorbell (full notice)

        // First CR was swallowed by the input box → worker still at prompt, task
        // still claimable. A watchdog tick before the retry window stays quiet.
        bus.reengageIdleWorkers();
        expect(launcher.woken.length, 1);
        expect(launcher.retried, isEmpty);

        // After the retry interval the watchdog retries via screen-gated delivery
        // (coordinator decides nudge CR vs re-paste; fake records the call).
        now += TeamBus.doorbellRetryMs;
        bus.reengageIdleWorkers();
        expect(
          launcher.woken.length,
          1,
        ); // no second full-notice paste from bus
        expect(launcher.retried.length, 1);
        expect(launcher.retried.single.memberId, 'w1');

        // Still stuck a window later → another retry-delivery tick.
        now += TeamBus.doorbellRetryMs;
        bus.reengageIdleWorkers();
        expect(launcher.woken.length, 1);
        expect(launcher.retried.length, 2);
      });
    },
  );

  test('reengageIdleWorkers stops once the worker claims (enters wait)', () {
    fakeAsync((async) {
      var now = 0;
      final launcher = FakeMemberLauncher();
      final bus = TeamBus(
        launcher: launcher,
        taskQueue: TaskQueue(),
        clock: () => now,
      );
      bus.declareMember(_idleAtPromptWorker('w1'));
      bus.addTasks('lead', [const TeamTaskDraft(title: 'a', brief: 'do a')]);
      async.flushMicrotasks();
      expect(launcher.woken.length, 1);

      // Worker responds: enters wait_for_message and claims the task.
      bus.receiveWork('w1');
      async.flushMicrotasks();

      // No claimable work remains → watchdog must not keep ringing.
      now += TeamBus.doorbellRetryMs * 3;
      bus.reengageIdleWorkers();
      expect(launcher.woken.length, 1);
    });
  });

  test(
    'reengageIdleWorkers re-rings a stranded unread-mail worker with the read notice',
    () {
      fakeAsync((async) {
        var now = 0;
        final launcher = FakeMemberLauncher();
        final bus = TeamBus(launcher: launcher, clock: () => now);
        final w = _idleAtPromptWorker('w1');
        bus.declareMember(w);
        w.inbox.deliver(
          TeamMessage(id: 'm1', from: 'lead', to: 'w1', content: 'hi'),
        );

        // First time the watchdog sees it (never doorbelled) → inject full notice.
        bus.reengageIdleWorkers();
        expect(launcher.woken.single.notice, TeamBus.doorbellNotice);

        // Swallowed CR → retry goes through retryDelivery (screen-gated in prod).
        now += TeamBus.doorbellRetryMs;
        bus.reengageIdleWorkers();
        expect(launcher.woken.length, 1);
        expect(launcher.retried, [
          (memberId: 'w1', notice: TeamBus.doorbellNotice),
        ]);
      });
    },
  );

  test('reengageIdleWorkers re-rings a stranded unread-mail team-lead', () {
    fakeAsync((async) {
      var now = 0;
      final launcher = FakeMemberLauncher();
      final bus = TeamBus(launcher: launcher, clock: () => now);
      // Lead already turned once, then sat at prompt with unread mail whose
      // first doorbell delivery was deferred (boot/surface) — the watchdog
      // must keep re-ringing like any other member.
      final lead = AgentNode.test(
        memberId: 'lead',
        lifecycle: MemberLifecycle.running,
        activity: MemberActivity.turnDoneReady,
        isTeamLead: true,
      )..hasCompletedTurn = true;
      bus.declareMember(lead);
      lead.inbox.deliver(
        TeamMessage(id: 'm1', from: 'worker', to: 'lead', content: 'hi'),
      );

      bus.reengageIdleWorkers();
      expect(launcher.woken.single.notice, TeamBus.doorbellNotice);

      now += TeamBus.doorbellRetryMs;
      bus.reengageIdleWorkers();
      expect(launcher.woken.length, 1);
      expect(launcher.retried, [
        (memberId: 'lead', notice: TeamBus.doorbellNotice),
      ]);
    });
  });

  test('reengageIdleWorkers does not wake a virgin un-turned team-lead', () {
    final launcher = FakeMemberLauncher();
    final bus = TeamBus(launcher: launcher);
    final lead = AgentNode.test(
      memberId: 'lead',
      lifecycle: MemberLifecycle.running,
      activity: MemberActivity.turnDoneReady,
      isTeamLead: true,
    );
    bus.declareMember(lead);
    lead.inbox.deliver(
      TeamMessage(id: 'm1', from: 'worker', to: 'lead', content: 'hi'),
    );

    // History compose owns the lead's first prompt — the watchdog must not
    // steal that first CR just because unread mail is queued.
    bus.reengageIdleWorkers();
    expect(launcher.woken, isEmpty);
    expect(launcher.retried, isEmpty);
  });

  test('reengageIdleWorkers never task-doorbells the team-lead', () {
    fakeAsync((async) {
      final launcher = FakeMemberLauncher();
      final bus = TeamBus(
        launcher: launcher,
        taskQueue: TaskQueue(),
        clock: () => 0,
      );
      final lead = AgentNode.test(
        memberId: 'lead',
        lifecycle: MemberLifecycle.running,
        activity: MemberActivity.turnDoneReady,
        isTeamLead: true,
      )..hasCompletedTurn = true;
      bus.declareMember(lead);
      bus.addTasks('lead', const [TeamTaskDraft(title: 'a', brief: 'do a')]);
      async.flushMicrotasks();
      expect(launcher.woken, isEmpty);

      for (var i = 0; i < 3; i++) {
        bus.reengageIdleWorkers();
        expect(launcher.woken, isEmpty, reason: 'lead is dispatch-only');
      }
    });
  });

  test('releaseTask returns a claimed task to pending', () {
    final bus = _busWithQueue(FakeMemberLauncher());
    final id = bus
        .addTasks('lead', [const TeamTaskDraft(title: 'a', brief: 'do a')])
        .single
        .id;
    final claimed = bus.claimNextTask('w1');
    expect(claimed!.status, TaskStatus.claimed);

    bus.releaseTask(id);
    expect(bus.listTasks(status: TaskStatus.pending).single.id, id);
  });
}
