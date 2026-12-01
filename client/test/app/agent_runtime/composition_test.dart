import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/app/bootstrap/agent_runtime_composition.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage/runtime_context.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show RuntimeTarget;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import '../../support/in_memory_filesystem.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('assembler builds every descriptor for one revision and root', () async {
    final storage = _storage('/tp-a');
    final composed = await _assembler().assemble(storage);
    addTearDown(composed.dispose);

    expect(composed.environment.planeId, 'local');
    expect(composed.environment.revision, 0);
    expect(composed.environment.rootIdentity, '/tp-a');
    expect(composed.runtime.registry.all, hasLength(11));
    expect(composed.runtime.registry.defaultId, const AgentId('claude'));

    final platform = composed.services.require<AgentPlatformServices>();
    expect(platform.rootIdentity, '/tp-a');
    // The host filesystem is the port itself; no adapter sits in between.
    expect(platform.fileSystem, isA<AgentWritableFileSystem>());
    expect(composed.services.supports(AgentCapabilitySource), isTrue);
    expect(composed.services.supports(AgentProvisioningServices), isTrue);
    expect(composed.services.supports(AgentIntegrationServices), isTrue);
    expect(composed.services.supports(AgentRuntimeServices), isTrue);
    expect(
      composed.services
          .require<AgentRuntimeServices>()
          .historyReader
          .isAvailable,
      isTrue,
    );
    await composed.journal.append(
      EventDraft(
        seat: const EventSeatRef(sessionId: 'session', memberId: 'member'),
        agentId: const AgentId('claude'),
        source: EventSource.runtime,
        occurredAt: DateTime.utc(2026, 11, 27),
        payload: const SessionStarted(),
      ),
    );
    expect(
      (await storage.context.fs.stat('/tp-a/runtime-events-v2')).isDirectory,
      isTrue,
    );
    expect(
      (await storage.context.fs.stat('/tp-a/runtime-events')).exists,
      isFalse,
    );
  });

  test('same revision on different roots has isolated journals', () async {
    final assembler = _assembler();
    final a = await assembler.assemble(_storage('/tp-a'));
    final b = await assembler.assemble(_storage('/tp-b'));
    addTearDown(a.dispose);
    addTearDown(b.dispose);

    expect(a.environment.revision, b.environment.revision);
    expect(a.environment.rootIdentity, isNot(b.environment.rootIdentity));
    expect(a.journal, isNot(same(b.journal)));
    expect(a.publisher, isNot(same(b.publisher)));

    const seat = EventSeatRef(sessionId: 'session', memberId: 'member');
    await a.journal.append(
      EventDraft(
        seat: seat,
        agentId: const AgentId('claude'),
        source: EventSource.runtime,
        occurredAt: DateTime.utc(2026, 11, 27),
        payload: const SessionStarted(),
      ),
    );

    expect(await a.journal.replay(seat).toList(), hasLength(1));
    expect(await b.journal.replay(seat).toList(), isEmpty);
  });

  test(
    'controller serializes plane swaps and publishes only the latest',
    () async {
      final storage = _storage('/tp-a');
      final errors = <Object>[];
      final controller = AgentRuntimeController(
        storage: storage,
        assembler: _assembler(),
        onError: (error, stackTrace) => errors.add(error),
      );
      addTearDown(controller.close);
      await controller.start();
      final first = controller.current!;

      await storage.swap(_context('/tp-b'));
      await Future<void>.delayed(Duration.zero);
      await controller.idle;
      final second = controller.current!;

      expect(second, isNot(same(first)));
      expect(second.environment.revision, 1);
      expect(second.environment.rootIdentity, '/tp-b');
      expect(() => first.publisher.publish(_envelope()), throwsStateError);

      await storage.swap(_context('/tp-c'));
      await storage.swap(_context('/tp-d'));
      await Future<void>.delayed(Duration.zero);
      await controller.idle;
      final latest = controller.current!;

      expect(latest, isNot(same(second)));
      expect(latest.environment.revision, 3);
      expect(latest.environment.rootIdentity, '/tp-d');
      expect(errors, isEmpty);

      await controller.close();
      expect(controller.current, isNull);
      expect(() => latest.publisher.publish(_envelope()), throwsStateError);
    },
  );
}

HomeStorage _storage(String root) => HomeStorage(_context(root));

RuntimeContext _context(String root) => RuntimeContext(
  target: RuntimeTarget.local(),
  filesystem: InMemoryFilesystem(),
  home: '/home/test',
  cwd: '/home/test',
  appDataRoot: root,
  paths: AppPaths(root),
);

EventEnvelope _envelope() => EventEnvelope(
  eventId: 'event-1',
  seat: const EventSeatRef(sessionId: 'session', memberId: 'member'),
  agentId: const AgentId('claude'),
  sequence: 1,
  occurredAt: DateTime.utc(2026, 11, 27),
  source: EventSource.runtime,
  payload: const SessionStarted(),
);

AgentRuntimeAssembler _assembler() => AgentRuntimeAssembler(
  capabilities: _Capabilities(),
  connectorFactory:
      ({
        required registry,
        required fileSystem,
        required planApplier,
        required environment,
        required launchPlanResolver,
      }) => _Connector(),
  recovery: _Recovery(),
  processStarter: _ProcessStarter(),
  planApplierFactory:
      ({
        required fileSystem,
        required applyJournalStore,
        required environment,
      }) => _PlanApplier(),
  applyJournalStoreFactory: (context, environment) => _JournalStore(),
  logger: _Logger(),
  clock: () => DateTime.utc(2026, 11, 27),
  idGenerator: () => 'event-1',
);

final class _Capabilities implements AgentCapabilitySource {
  @override
  bool supports(Type port) => port == AgentCapabilitySource;

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) => const [];
}

final class _Connector implements SeatConnector {
  @override
  Future<SeatChannel> connect(SeatBinding binding) =>
      throw UnimplementedError('not used by composition tests');
}

final class _Recovery implements SeatRecoveryHandler {
  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async => SeatRecoveryOutcome.failed;
}

final class _ProcessStarter implements ProcessStarter {
  @override
  Future<ProcessIo> start({
    required String executable,
    required List<String> arguments,
    required Map<String, String> environment,
    required String workingDirectory,
  }) => throw UnimplementedError('not used by composition tests');
}

final class _PlanApplier implements PlanApplier {
  @override
  Future<ApplyResult> apply(ApplyPlan plan) =>
      throw UnimplementedError('not used by composition tests');
}

final class _JournalStore implements ApplyJournalStore {
  @override
  Future<List<ApplyJournalEntry>> read(String key) async => const [];

  @override
  Future<void> append(String key, ApplyJournalEntry entry) async {}

  @override
  Future<T> runExclusive<T>(String key, Future<T> Function() action) =>
      action();
}

final class _Logger implements AgentRuntimeLogger {
  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) {}
}
