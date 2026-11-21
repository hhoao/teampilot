import 'dart:convert';
import 'dart:io';

/// Process spawn shape shared with `dart:io`'s `Process.run`.
///
/// Same shape as the app's `cli_tool_locator.ProcessRunner`, so an existing
/// runner can be passed straight through without an adapter.
typedef CliProcessRunner =
    Future<ProcessResult> Function(
      String executable,
      List<String> arguments, {
      Map<String, String>? environment,
      Encoding? stdoutEncoding,
      Encoding? stderrEncoding,
    });
