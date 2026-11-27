import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

final class LocalProcessByteTransport implements ByteTransport {
  const LocalProcessByteTransport(this.starter);

  final ProcessStarter starter;

  @override
  Future<ByteChannel> open(SpawnPlan plan) async {
    final process = await starter.start(
      executable: plan.executable,
      arguments: plan.arguments,
      environment: plan.environment,
      workingDirectory: plan.workingDirectory,
    );
    return _ProcessByteChannel(process);
  }
}

final class _ProcessByteChannel implements ByteChannel {
  _ProcessByteChannel(this._process);

  final ProcessIo _process;
  bool _inputClosed = false;
  Future<void>? _closeFuture;

  @override
  Stream<Uint8List> get input => _process.stdout;

  @override
  Stream<Uint8List> get stderr => _process.stderr;

  @override
  Future<int> get exitCode => _process.exitCode;

  @override
  void write(Uint8List data) => _process.write(data);

  @override
  Future<void> closeInput() async {
    if (_inputClosed) return;
    _inputClosed = true;
    await _process.closeInput();
  }

  @override
  Future<void> close() => _closeFuture ??= _process.close();
}

final class FileApplyJournalStore implements ApplyJournalStore {
  FileApplyJournalStore(this.directory);

  final String directory;

  File _file(String key) =>
      File(p.join(directory, '${sha256.convert(utf8.encode(key))}.jsonl'));

  @override
  Future<List<ApplyJournalEntry>> read(String key) async {
    final file = _file(key);
    if (!await file.exists()) return [];
    final entries = <ApplyJournalEntry>[];
    for (final line in await file.readAsLines()) {
      if (line.trim().isEmpty) continue;
      final json = jsonDecode(line);
      if (json is! Map<String, Object?>) {
        throw const FormatException('Invalid apply journal entry');
      }
      entries.add(
        ApplyJournalEntry(
          planDigest: json['planDigest']! as String,
          operationId: json['operationId']! as String,
          completed: json['completed']! as bool,
          path: json['path'] as String?,
          resultSha256: json['sha256'] as String?,
        ),
      );
    }
    return entries;
  }

  @override
  Future<void> append(String key, ApplyJournalEntry entry) async {
    final file = _file(key);
    await file.parent.create(recursive: true);
    await file.writeAsString(
      '${jsonEncode(entry.toJson())}\n',
      mode: FileMode.append,
      flush: true,
    );
  }

  @override
  Future<T> runExclusive<T>(String key, Future<T> Function() action) async {
    final lock = File('${_file(key).path}.lock');
    await lock.parent.create(recursive: true);
    while (true) {
      try {
        await lock.create(exclusive: true);
      } on FileSystemException {
        if (!await lock.exists()) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        continue;
      }
      try {
        return await action();
      } finally {
        await lock.delete();
      }
    }
  }
}

final class RejectingArtifactStepRunner implements ArtifactStepRunner {
  const RejectingArtifactStepRunner();

  @override
  Future<void> run({
    required String stepId,
    required String idempotencyKey,
    required Map<String, String> arguments,
    required Map<String, String> environment,
  }) => throw UnsupportedError('Artifact step $stepId is not supported');
}

/// Package seats surface auth expiry to the session adapter, which owns the
/// interactive provider refresh and relaunch flow. Reconnecting the same stale
/// launch plan here would fail again, so the seat closes deterministically.
final class UserActionSeatRecoveryHandler implements SeatRecoveryHandler {
  const UserActionSeatRecoveryHandler();

  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async => SeatRecoveryOutcome.needsUserAction;
}

final class RevisionLaunchPlanResolver implements LaunchPlanResolver {
  final _plans = <String, LaunchPlan>{};

  void register(LaunchPlan plan) => _plans[plan.digest] = plan;

  @override
  LaunchPlan resolve(SeatBinding binding) {
    final plan = _plans[binding.launchPlanDigest];
    if (plan == null) {
      throw StateError('No launch plan for ${binding.launchPlanDigest}');
    }
    return plan;
  }
}

final class UnsupportedTrustPolicyCodec implements TrustPolicyCodec {
  const UnsupportedTrustPolicyCodec();

  @override
  TrustPolicyFormat get format => TrustPolicyFormat.text;

  @override
  String get relativePath => '.teampilot-trust';

  @override
  TrustPolicyDocument decode(List<int> bytes) =>
      throw UnsupportedError('Trust policy decoding is not configured');

  @override
  TrustPolicyDocument merge(
    TrustPolicyDocument? current,
    TrustPolicy requested,
  ) => throw UnsupportedError('Trust policy merging is not configured');

  @override
  ConfigPlan createPlan(
    TrustPolicyDocument document, {
    required String configRoot,
    required PlanPathStyle pathStyle,
  }) => throw UnsupportedError('Trust policy planning is not configured');
}

final class LocalLaunchPermissionPolicy implements LaunchPermissionPolicy {
  const LocalLaunchPermissionPolicy();

  @override
  Set<LaunchSecurityPolicy> policiesFor(
    AgentProtocol protocol,
    ExecutionTransport transport,
  ) => switch ((protocol, transport)) {
    (AgentProtocol.acp, ExecutionTransport.localPipe) ||
    (
      AgentProtocol.acp,
      ExecutionTransport.sshExec,
    ) => {LaunchSecurityPolicy.fullAccess, LaunchSecurityPolicy.ask},
    (AgentProtocol.tui, ExecutionTransport.localPty) ||
    (
      AgentProtocol.tui,
      ExecutionTransport.sshPty,
    ) => {LaunchSecurityPolicy.fullAccess, LaunchSecurityPolicy.ask},
    (AgentProtocol.headless, ExecutionTransport.localPipe) => {
      LaunchSecurityPolicy.fullAccess,
    },
    _ => const {},
  };

  @override
  bool supportsUserConfiguration(
    AgentProtocol protocol,
    ExecutionTransport transport,
  ) => false;
}

final class LocalLaunchPreflight implements LaunchPreflight {
  const LocalLaunchPreflight();

  @override
  Future<List<AgentDiagnostic>> check(
    LaunchIntent intent,
    AgentManifest manifest,
  ) async {
    final localLaunch = switch (intent.transport) {
      ExecutionTransport.localPipe =>
        intent.protocol == AgentProtocol.acp ||
            intent.protocol == AgentProtocol.headless,
      ExecutionTransport.localPty => intent.protocol == AgentProtocol.tui,
      _ => false,
    };
    if (!localLaunch || intent.target.kind != WorkTargetKind.local) {
      return const [
        AgentDiagnostic(
          code: 'transport_not_configured',
          message: 'Only configured local pipe and PTY execution is supported',
        ),
      ];
    }
    if (intent.target.executable == null ||
        intent.target.executable!.trim().isEmpty ||
        intent.target.configDirectory == null ||
        intent.target.configDirectory!.trim().isEmpty) {
      return const [
        AgentDiagnostic(
          code: 'local_launch_incomplete',
          message: 'Local executable and config directory are required',
        ),
      ];
    }
    return const [];
  }
}
