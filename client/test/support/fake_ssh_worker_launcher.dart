import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/ssh/ssh_transport_close.dart';
import 'package:teampilot/services/ssh/worker/ssh_worker_entry.dart';
import 'package:teampilot/services/ssh/worker/ssh_worker_protocol.dart';
import 'package:teampilot/services/ssh/worker/ssh_worker_storage_types.dart';

/// Lets a test answer any worker request itself. Return null to fall back to
/// the launcher's built-in storage behaviour.
typedef FakeWorkerRequestHandler =
    FutureOr<SshWorkerReply?> Function(SshWorkerRequest request);

/// In-process stand-in for a profile worker.
///
/// The factory only ever talks to a worker through the [SshWorkerLauncher]
/// message boundary, so a fake launcher exercises the shipping path instead of
/// a parallel direct-client adapter.
final class FakeSshWorkerLauncher implements SshWorkerLauncher {
  FakeSshWorkerLauncher({
    this.connectGate,
    this.connectFailures = 0,
    this.connectErrorCode = 'connection_refused',
    this.connectFailureFor,
    this.onConnect,
    this.realpathFailures = 0,
    this.runGate,
    this.runErrorCode,
    this.runResult,
    this.onRun,
    this.failOperations = const {},
    this.onRequest,
  });

  /// Awaited before a `connectStorage` request is answered.
  final Future<void>? connectGate;

  /// Number of initial `connectStorage` requests answered with
  /// [connectErrorCode].
  int connectFailures;

  final String connectErrorCode;

  /// Per-profile connect refusal, checked before [connectFailures].
  final bool Function(SshProfile profile)? connectFailureFor;

  final void Function(SshProfile profile, int attempt)? onConnect;

  /// Number of initial `realpathSftp` (keepalive probe) requests that fail.
  int realpathFailures;

  /// Awaited before a `runStorage` request is answered.
  final Future<void>? runGate;

  final String? runErrorCode;
  final SshWorkerRunResult? runResult;
  final void Function(String command, Uint8List? stdin)? onRun;

  /// Operations answered with a generic failure instead of their built-in
  /// success reply.
  final Set<SshWorkerOperation> failOperations;

  final FakeWorkerRequestHandler? onRequest;

  int spawnCount = 0;
  int shutdownCount = 0;
  int connectAttempts = 0;
  final List<SshWorkerOperation> operations = <SshWorkerOperation>[];
  final List<String> dialedHosts = <String>[];
  final List<SshProfile> spawnedProfiles = <SshProfile>[];
  final List<int> connectTimeouts = <int>[];
  final List<String> runCommands = <String>[];
  final List<Uint8List?> runPayloads = <Uint8List?>[];
  final List<String> memberCommands = <String>[];

  final Map<int, SshProfile> _profiles = <int, SshProfile>{};
  final Map<int, StreamController<Object?>> _messages =
      <int, StreamController<Object?>>{};
  final Map<int, ReceivePort> _ports = <int, ReceivePort>{};

  @override
  Future<SshWorkerLaunch> spawn({
    required SshProfile profile,
    required int generation,
    required String debugName,
  }) async {
    spawnCount++;
    dialedHosts.add(profile.host);
    spawnedProfiles.add(profile);
    _profiles[generation] = profile;
    final messages = StreamController<Object?>.broadcast();
    _messages[generation] = messages;
    final commands = ReceivePort();
    _ports[generation] = commands;
    commands.listen((wire) async {
      final request = SshWorkerRequest.fromWire(wire);
      operations.add(request.operation);
      final override = await onRequest?.call(request);
      if (override != null) {
        _reply(messages, override);
        return;
      }
      if (failOperations.contains(request.operation)) {
        _reply(
          messages,
          SshWorkerReply.failure(
            request.requestId,
            SshWorkerErrorRecord(
              code: 'unsupported_operation',
              message: request.operation.name,
            ),
          ),
        );
        return;
      }
      switch (request.operation) {
        case SshWorkerOperation.connectStorage:
          await _connectStorage(generation, request, messages);
        case SshWorkerOperation.runStorage:
          await _runStorage(request, messages);
        case SshWorkerOperation.realpathSftp:
          if (realpathFailures > 0) {
            realpathFailures--;
            _reply(
              messages,
              SshWorkerReply.failure(
                request.requestId,
                const SshWorkerErrorRecord(
                  code: 'sftp_error',
                  message: 'probe failed',
                ),
              ),
            );
            return;
          }
          _reply(
            messages,
            SshWorkerReply.success(
              request.requestId,
              result: <String, Object?>{'path': '.'},
            ),
          );
        case SshWorkerOperation.runMember:
          final command = request.args['command'] as String? ?? '';
          memberCommands.add(command);
          _reply(
            messages,
            SshWorkerReply.success(
              request.requestId,
              result: _defaultRunResult().toWire(),
            ),
          );
        case SshWorkerOperation.startMemberExec:
          final execId = request.args['execId'] as String? ?? 'exec';
          _reply(
            messages,
            SshWorkerReply.success(
              request.requestId,
              result: <String, Object?>{'execId': execId},
            ),
          );
          messages.add(
            SshWorkerEvent.execOutput(
              streamId: execId,
              sequence: 0,
              bytes: Uint8List(0),
              isFinal: true,
              exitCode: 0,
            ).toWire(),
          );
        case SshWorkerOperation.shutdown:
          shutdownCount++;
          _reply(messages, SshWorkerReply.success(request.requestId));
        default:
          _reply(messages, SshWorkerReply.success(request.requestId));
      }
    });
    return SshWorkerLaunch(
      workerIdentity: Object(),
      commands: commands.sendPort,
      messages: messages.stream,
      close: () async {
        commands.close();
        _ports.remove(generation);
        if (!messages.isClosed) await messages.close();
      },
    );
  }

  Future<void> _connectStorage(
    int generation,
    SshWorkerRequest request,
    StreamController<Object?> messages,
  ) async {
    connectAttempts++;
    final timeoutMs = request.args['timeoutMs'];
    if (timeoutMs is int) connectTimeouts.add(timeoutMs);
    final profile = _profiles[generation]!;
    await connectGate;
    onConnect?.call(profile, connectAttempts);
    final refused =
        (connectFailureFor?.call(profile) ?? false) ||
        (connectFailures > 0 && connectFailures-- > 0);
    if (refused) {
      _reply(
        messages,
        SshWorkerReply.failure(
          request.requestId,
          SshWorkerErrorRecord(
            code: connectErrorCode,
            message: connectErrorCode,
          ),
        ),
      );
      return;
    }
    _reply(messages, SshWorkerReply.success(request.requestId));
  }

  Future<void> _runStorage(
    SshWorkerRequest request,
    StreamController<Object?> messages,
  ) async {
    final command = request.args['command'] as String? ?? '';
    runCommands.add(command);
    runPayloads.add(request.payload);
    onRun?.call(command, request.payload);
    await runGate;
    final errorCode = runErrorCode;
    if (errorCode != null) {
      _reply(
        messages,
        SshWorkerReply.failure(
          request.requestId,
          SshWorkerErrorRecord(code: errorCode, message: errorCode),
        ),
      );
      return;
    }
    _reply(
      messages,
      SshWorkerReply.success(
        request.requestId,
        result: (runResult ?? _defaultRunResult()).toWire(),
      ),
    );
  }

  SshWorkerRunResult _defaultRunResult() => SshWorkerRunResult(
    stdout: Uint8List.fromList(utf8.encode('ok')),
    stderr: Uint8List(0),
    exitCode: 0,
    signalName: null,
  );

  void _reply(StreamController<Object?> messages, SshWorkerReply reply) {
    if (messages.isClosed) return;
    messages.add(reply.toWire());
  }

  /// Emits a transport-close event for [generation], as the real worker does
  /// when its SSH connection drops or a plane is closed.
  void emitTransportClosed(
    int generation, {
    SshTransportPlane plane = SshTransportPlane.storage,
    SshTransportCloseReason reason = SshTransportCloseReason.transportError,
    String? streamId,
  }) {
    emitEvent(
      generation,
      SshWorkerEvent.transportClosed(
        plane: plane,
        reason: reason,
        streamId: streamId,
      ),
    );
  }

  void emitEvent(int generation, SshWorkerEvent event) {
    final messages = _messages[generation];
    if (messages == null || messages.isClosed) return;
    messages.add(event.toWire());
  }

  /// Closes every command port without waiting for a shutdown reply.
  void dispose() {
    for (final port in _ports.values) {
      port.close();
    }
    _ports.clear();
    for (final messages in _messages.values) {
      if (!messages.isClosed) unawaited(messages.close());
    }
    _messages.clear();
  }
}
