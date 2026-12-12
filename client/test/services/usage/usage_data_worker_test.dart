import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:teampilot_common/teampilot_common.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/models/session_usage_dashboard.dart';
import 'package:teampilot/models/session_usage_pricing.dart';
import 'package:teampilot/services/usage/usage_data_worker.dart';

SessionUsageEvent _event({
  required String id,
  int output = 1,
  int timestampMs = 100,
  AgentId cli = const AgentId('claude'),
}) {
  return SessionUsageEvent(
    requestId: id,
    cli: cli,
    model: 'm',
    inputTokens: 10,
    outputTokens: output,
    cacheReadTokens: 0,
    cacheCreationTokens: 0,
    inputSemantics: UsageInputSemantics.fresh,
    timestampMs: timestampMs,
    sessionId: 's1',
  );
}

Uint8List _jsonl(List<SessionUsageEvent> events, {int revision = 0}) =>
    Uint8List.fromList(
      utf8.encode(
        [
          for (final event in events)
            jsonEncode({'rev': revision, 'event': event.toJson()}),
        ].join('\n'),
      ),
    );

UsageLoad _load(
  UsageSource source, {
  UsageFilter filter = const UsageFilter(),
  int nowMs = 1000,
}) {
  return UsageLoad(
    source: source,
    attribution: const UsageAttribution(),
    pricing: const UsagePricingCatalog(),
    filter: filter,
    nowMs: nowMs,
  );
}

void main() {
  group('decodeUsageEvents', () {
    test('higher revision replaces a duplicate request id', () {
      final older = _event(id: 'a', output: 1);
      final newer = _event(id: 'a', output: 9);
      final source = UsageSource(
        eventsJsonl: Uint8List.fromList(
          '${jsonEncode({'rev': 0, 'event': older.toJson()})}\n'
                  '${jsonEncode({'rev': 2, 'event': newer.toJson()})}\n'
              .codeUnits,
        ),
      );

      final events = decodeUsageEvents(source);

      expect(events, hasLength(1));
      expect(events.single.outputTokens, 9);
    });

    test('cursor events override base and the result is time-sorted', () {
      final base = _event(id: 'a', output: 1, timestampMs: 300);
      final other = _event(id: 'b', output: 2, timestampMs: 200);
      final cursor = _event(
        id: 'a',
        output: 7,
        timestampMs: 100,
        cli: AgentId('cursor'),
      );
      final source = UsageSource(
        eventsJsonl: _jsonl([base, other]),
        cursorEvents: [cursor],
      );

      final events = decodeUsageEvents(source);

      expect(events.map((e) => e.requestId), ['a', 'b']);
      expect(events.first.outputTokens, 7);
      expect(events.first.cli, const AgentId('cursor'));
    });

    test('malformed and blank lines are skipped', () {
      final good = _event(id: 'a');
      final source = UsageSource(
        eventsJsonl: Uint8List.fromList(
          '\nnot json\n'
                  '${jsonEncode({'rev': 0, 'event': good.toJson()})}\n'
                  '{"rev":0}\n'
              .codeUnits,
        ),
      );

      final events = decodeUsageEvents(source);

      expect(events.map((e) => e.requestId), ['a']);
    });

    test('UsageSource.fromEvents round-trips through the decoder', () {
      final events = [
        _event(id: 'a', timestampMs: 200),
        _event(id: 'b', timestampMs: 100),
      ];

      final decoded = decodeUsageEvents(UsageSource.fromEvents(events));

      expect(decoded.map((e) => e.requestId), ['b', 'a']);
      expect(decoded.first.outputTokens, events.last.outputTokens);
    });
  });

  group('IsolateUsageDataWorker', () {
    test('load and compute run in a resident isolate', () async {
      final worker = IsolateUsageDataWorker();
      addTearDown(worker.close);
      final source = UsageSource.fromEvents([
        _event(id: 'a', output: 1, cli: const AgentId('claude')),
        _event(id: 'b', output: 2, cli: const AgentId('codex')),
      ]);

      final initial = await worker.load(_load(source));
      expect(initial.summary.requests, 2);

      final filtered = await worker.compute(
        const UsageFilter(cli: AgentId('codex')),
        1000,
      );

      expect(filtered.summary.requests, 1);
      expect(filtered.summary.totalTokens, 12);
    });

    test('load reads a local store file inside the worker', () async {
      final dir = await Directory.systemTemp.createTemp('usage-worker-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File(p.join(dir.path, 'events.jsonl'));
      await file.writeAsBytes(_jsonl([_event(id: 'a'), _event(id: 'b')]));

      final worker = IsolateUsageDataWorker();
      addTearDown(worker.close);
      final dashboard = await worker.load(
        _load(UsageSource.localFile(localPath: file.path)),
      );

      expect(dashboard.summary.requests, 2);
      expect(dashboard.summary.totalTokens, 22);
    });
  });

  group('UsageStoreWorker', () {
    test('plans inserts, updates, and skips against the file index', () async {
      final dir = await Directory.systemTemp.createTemp('usage-store-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File(p.join(dir.path, 'events.jsonl'));
      await file.writeAsBytes(_jsonl([_event(id: 'a', output: 5)]));

      final worker = InlineUsageDataWorker();
      addTearDown(worker.close);
      final plan = await worker.planUpsert(
        UsageUpsertRequest(
          path: file.path,
          fingerprint: 'fp1',
          events: [
            _event(id: 'a', output: 9),
            _event(id: 'b'),
            _event(id: 'a', output: 3),
          ],
        ),
      );

      expect(plan.inserted, 1);
      expect(plan.updated, 1);
      expect(plan.skipped, 1);
      expect(plan.lineCount, 3);
      expect(plan.lines.trim().split('\n'), hasLength(2));

      final snapshot = await worker.storeSnapshot(
        path: file.path,
        fingerprint: 'fp1',
      );
      expect(snapshot.lineCount, 3);
      expect(snapshot.eventCount, 2);
    });

    test('the resident isolate plans against a local file', () async {
      final dir = await Directory.systemTemp.createTemp('usage-store-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File(p.join(dir.path, 'events.jsonl'));
      await file.writeAsBytes(_jsonl([_event(id: 'a', output: 5)]));

      final worker = IsolateUsageDataWorker();
      addTearDown(worker.close);
      final plan = await worker.planUpsert(
        UsageUpsertRequest(
          path: file.path,
          fingerprint: 'fp1',
          events: [
            _event(id: 'a', output: 9),
            _event(id: 'b'),
          ],
        ),
      );

      expect(plan.updated, 1);
      expect(plan.inserted, 1);
      await file.writeAsString('\n${plan.lines}', mode: FileMode.append);
      await worker.markStoreFingerprint(file.path, 'fp2');

      final snapshot = await worker.storeSnapshot(
        path: file.path,
        fingerprint: 'fp2',
      );
      expect(snapshot.lineCount, 3);
      expect(snapshot.eventCount, 2);

      final dashboard = await worker.load(
        _load(UsageSource.localFile(localPath: file.path)),
      );
      expect(dashboard.summary.requests, 2);
      expect(dashboard.summary.totalTokens, 30);
    });

    test('reloadStore drops the cached index', () async {
      final dir = await Directory.systemTemp.createTemp('usage-store-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File(p.join(dir.path, 'events.jsonl'));
      await file.writeAsBytes(_jsonl([_event(id: 'a')]));

      final worker = InlineUsageDataWorker();
      addTearDown(worker.close);
      await worker.storeSnapshot(path: file.path, fingerprint: 'fp1');

      // Another writer appends while keeping the same fingerprint token.
      await file.writeAsBytes(
        Uint8List.fromList([
          ...await file.readAsBytes(),
          ...utf8.encode(
            '\n${jsonEncode({'rev': 0, 'event': _event(id: 'b').toJson()})}',
          ),
        ]),
      );
      await worker.reloadStore(file.path);

      final snapshot = await worker.storeSnapshot(
        path: file.path,
        fingerprint: 'fp1',
      );
      expect(snapshot.eventCount, 2);
    });
  });

  group('InlineUsageDataWorker', () {
    test(
      'load builds a dashboard and compute reuses the loaded events',
      () async {
        final worker = InlineUsageDataWorker();
        addTearDown(worker.close);
        final source = UsageSource.fromEvents([
          _event(id: 'a', output: 1, cli: const AgentId('claude')),
          _event(id: 'b', output: 2, cli: const AgentId('codex')),
        ]);

        final initial = await worker.load(_load(source));
        expect(initial.summary.requests, 2);

        final filtered = await worker.compute(
          const UsageFilter(cli: AgentId('codex')),
          1000,
        );

        expect(filtered.summary.requests, 1);
        expect(filtered.summary.totalTokens, 12);
      },
    );

    test('compute with new pricing reprices without a reload', () async {
      final worker = InlineUsageDataWorker();
      addTearDown(worker.close);
      final source = UsageSource.fromEvents([_event(id: 'a', output: 0)]);
      final pricing = UsagePricingCatalog(
        userRules: const [
          UsagePriceRule(model: 'm', inputPerMillion: 1, outputPerMillion: 0),
        ],
      );

      final before = await worker.load(_load(source));
      final after = await worker.compute(
        const UsageFilter(),
        1000,
        pricing: pricing,
      );

      expect(before.summary.pricedEvents, 0);
      expect(after.summary.pricedEvents, 1);
      expect(after.summary.costMicroUsd, greaterThan(0));
    });
  });
}
