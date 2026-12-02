import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../utils/logging/logger.dart';

/// Result of one hosted-service command.
class TerminalResourceCommandResult {
  const TerminalResourceCommandResult({
    required this.exitCode,
    this.stdout = '',
    this.stderr = '',
    this.pid,
  });

  final int exitCode;
  final String stdout;
  final String stderr;

  /// Child pid for a foreground launch (when [keepAlive] is true).
  final int? pid;
}

/// Runs one command for [TerminalResourceService]. Tests inject a fake.
typedef TerminalResourceCommandRunner =
    Future<TerminalResourceCommandResult> Function(
      String executable,
      List<String> arguments, {
      required Duration timeout,
      required bool keepAlive,
    });

class _HostedResource {
  _HostedResource({
    required this.spec,
    required this.executable,
    required this.pid,
  });

  final HostedTerminalResourceSpec spec;
  final String executable;
  final int pid;
}

/// Host-owned registry of long-running terminal resources.
///
/// One instance is shared by the agent host environment and Resource Manager.
/// Starting an id twice reuses the same entry; a launcher that exits after
/// leaving a daemon behind recovers the daemon pid from its status command.
class TerminalResourceService extends ChangeNotifier
    implements TerminalResourceHost {
  TerminalResourceService({
    TerminalResourceCommandRunner? runCommand,
    bool Function(int pid)? isProcessAlive,
    bool Function(int pid)? killPid,
    this.startTimeout = const Duration(seconds: 20),
    this.statusTimeout = const Duration(seconds: 5),
    this.stopTimeout = const Duration(seconds: 10),
  }) : _runCommand = runCommand ?? _defaultRunCommand,
       _isProcessAlive = isProcessAlive ?? _defaultIsProcessAlive,
       _killPid = killPid ?? Process.killPid;

  /// Process-wide instance wired into the production host environment.
  ///
  /// Tests may replace it, but should restore it in `tearDown`.
  static TerminalResourceService instance = TerminalResourceService();

  final TerminalResourceCommandRunner _runCommand;
  final bool Function(int pid) _isProcessAlive;
  final bool Function(int pid) _killPid;
  final Duration startTimeout;
  final Duration statusTimeout;
  final Duration stopTimeout;

  final Map<String, _HostedResource> _byId = {};
  final Map<String, Future<int?>> _inFlight = {};

  @override
  Listenable get changes => this;

  @override
  List<HostedTerminalResourceSnapshot> get resources => [
    for (final entry in _byId.values)
      if (_isProcessAlive(entry.pid))
        HostedTerminalResourceSnapshot(
          id: entry.spec.id,
          displayName: entry.spec.displayName,
          pid: entry.pid,
        ),
  ];

  bool isRunning(String id) {
    final entry = _byId[id];
    return entry != null && _isProcessAlive(entry.pid);
  }

  @override
  Future<int?> ensureStarted(
    HostedTerminalResourceSpec spec, {
    required String executable,
  }) {
    final existing = _byId[spec.id];
    if (existing != null && _isProcessAlive(existing.pid)) {
      return Future<int?>.value(existing.pid);
    }
    if (existing != null) {
      _byId.remove(spec.id);
      notifyListeners();
    }
    final inflight = _inFlight[spec.id];
    if (inflight != null) return inflight;

    final task = _start(spec, executable).whenComplete(() {
      _inFlight.remove(spec.id);
    });
    _inFlight[spec.id] = task;
    return task;
  }

  Future<int?> _start(
    HostedTerminalResourceSpec spec,
    String executable,
  ) async {
    final launcher = spec.parsePid == null && spec.statusArguments.isEmpty;
    int? pid;
    try {
      final started = await _runCommand(
        executable,
        spec.arguments,
        timeout: startTimeout,
        keepAlive: launcher,
      );
      pid = started.pid;
    } on Object catch (error, stackTrace) {
      // A failed start may still mean the daemon is already up; the status
      // command below decides. Only log when there is no status probe.
      if (spec.parsePid == null || spec.statusArguments.isEmpty) {
        AppLogger.instance.w(
          'TerminalResourceService start failed for ${spec.id}',
          error: error,
          stackTrace: stackTrace,
        );
        return null;
      }
    }

    if (spec.parsePid != null && spec.statusArguments.isNotEmpty) {
      // A just-launched daemon can report "starting" before it has a pid.
      for (var attempt = 0; attempt < 3 && pid == null; attempt++) {
        if (attempt > 0) {
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
        pid = await _readPid(spec, executable);
      }
    }
    if (pid == null) return null;

    _byId[spec.id] = _HostedResource(
      spec: spec,
      executable: executable,
      pid: pid,
    );
    notifyListeners();
    return pid;
  }

  Future<int?> _readPid(
    HostedTerminalResourceSpec spec,
    String executable,
  ) async {
    try {
      final status = await _runCommand(
        executable,
        spec.statusArguments,
        timeout: statusTimeout,
        keepAlive: false,
      );
      if (status.exitCode != 0) return null;
      return spec.parsePid?.call(status.stdout);
    } on Object catch (error, stackTrace) {
      AppLogger.instance.w(
        'TerminalResourceService status failed for ${spec.id}',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  @override
  Future<void> stop(String id) async {
    final entry = _byId.remove(id);
    if (entry == null) return;
    notifyListeners();
    try {
      if (entry.spec.stopArguments.isNotEmpty) {
        await _runCommand(
          entry.executable,
          entry.spec.stopArguments,
          timeout: stopTimeout,
          keepAlive: false,
        );
        return;
      }
      _killPid(entry.pid);
    } on Object catch (error, stackTrace) {
      AppLogger.instance.w(
        'TerminalResourceService stop failed for $id',
        error: error,
        stackTrace: stackTrace,
      );
      // Re-add so the row does not vanish when we could not stop it.
      _byId[id] = entry;
      notifyListeners();
    }
  }

  static Future<TerminalResourceCommandResult> _defaultRunCommand(
    String executable,
    List<String> arguments, {
    required Duration timeout,
    required bool keepAlive,
  }) async {
    final Process process;
    try {
      process = await Process.start(executable, arguments);
    } on Object {
      return const TerminalResourceCommandResult(exitCode: -1);
    }
    final stdout = process.stdout.transform(utf8.decoder).join();
    final stderr = process.stderr.transform(utf8.decoder).join();
    if (keepAlive) {
      final code = await Future.any<int?>([
        process.exitCode,
        Future<int?>.delayed(const Duration(milliseconds: 300), () => null),
      ]);
      if (code == null) {
        unawaited(stdout.then((_) {}, onError: (Object _) {}));
        unawaited(stderr.then((_) {}, onError: (Object _) {}));
        return TerminalResourceCommandResult(exitCode: 0, pid: process.pid);
      }
      return TerminalResourceCommandResult(
        exitCode: code,
        stdout: await stdout,
        stderr: await stderr,
      );
    }
    try {
      final code = await process.exitCode.timeout(timeout);
      return TerminalResourceCommandResult(
        exitCode: code,
        stdout: await stdout,
        stderr: await stderr,
      );
    } on TimeoutException {
      process.kill();
      unawaited(stdout.then((_) {}, onError: (Object _) {}));
      unawaited(stderr.then((_) {}, onError: (Object _) {}));
      return const TerminalResourceCommandResult(exitCode: -1);
    }
  }

  static bool _defaultIsProcessAlive(int pid) {
    if (pid <= 0) return false;
    if (Platform.isLinux || Platform.isMacOS) {
      try {
        final result = Process.runSync('kill', ['-0', '$pid']);
        return result.exitCode == 0;
      } on Object {
        return false;
      }
    }
    return true;
  }
}
