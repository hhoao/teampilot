import 'dart:convert';

import 'package:teampilot/services/git/git_command_runner.dart';

/// Records git invocations and returns scripted results.
///
/// `runInDirectory` matches by the args joined with spaces (prefix match);
/// `runRaw` matches by the args after `-C <dir>` (prefix match, so a `show :x`
/// key works). Set [rawHandler] when a test needs order-dependent responses;
/// returning null falls through to [rawResponses].
class FakeGitCommandRunner implements GitCommandRunner {
  final Map<String, GitCommandResult> inDirResponses = {};
  final Map<String, GitRawResult> rawResponses = {};
  final List<List<String>> inDirCalls = [];
  final List<List<String>> rawCalls = [];
  final List<String?> rawStdin = [];
  Future<GitRawResult?> Function(List<String> args, String? stdinText)?
  rawHandler;

  @override
  Future<bool> get isAvailable async => true;

  @override
  Future<GitCommandResult> runInDirectory(
    String dir,
    List<String> args, {
    Map<String, String>? environment,
  }) async {
    inDirCalls.add(args);
    final key = args.join(' ');
    for (final entry in inDirResponses.entries) {
      if (key.startsWith(entry.key)) return entry.value;
    }
    return const GitCommandResult(exitCode: 0, stdout: '', stderr: '');
  }

  @override
  Future<GitRawResult> runRaw(
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
    String? stdinText,
    bool allowFailure = false,
    Duration? timeout,
  }) async {
    rawCalls.add(args);
    rawStdin.add(stdinText);
    final handled = await rawHandler?.call(args, stdinText);
    if (handled != null) return handled;
    final cIndex = args.indexOf('-C');
    final key = args.sublist(cIndex + 2).join(' ');
    for (final entry in rawResponses.entries) {
      if (key.startsWith(entry.key)) return entry.value;
    }
    return const GitRawResult(exitCode: 0, stdout: [], stderr: '');
  }

  @override
  Future<void> runToFile(
    List<String> args,
    String destPath, {
    String? workingDirectory,
    Map<String, String>? environment,
    Duration? timeout,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<GitCommandResult> runScript(
    String script, {
    String? workingDirectory,
    Map<String, String>? environment,
    String? stdinText,
    Duration? timeout,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<GitCapability> probe() async => GitCapability.unavailable;
}

String decodeRaw(GitRawResult result) =>
    utf8.decode(result.stdout, allowMalformed: true);
