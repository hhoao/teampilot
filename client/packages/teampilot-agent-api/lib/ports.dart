// Flutter-free port contracts. Pure-Dart host code (`services/io/filesystem.dart`,
// isolate workers) must import this entry point instead of the main barrel, so a
// port type never drags `package:flutter/widgets.dart` into a background isolate.
export 'src/agent_ports.dart';
export 'src/mcp/mcp_oauth_policy.dart';
