import 'package:flutter/foundation.dart';
import 'package:teampilot_common/agent_id.dart';

import '../agent_ports.dart';
import 'cli_bootstrap_entry.dart';

/// Runtime services wired into the CLI registry after the home context is
/// ready.
///
/// This is the host-assembly protocol, not data: the app builds one map of
/// entries and injects it into its registry. It lives in this package so agent
/// packages can see the entry type without importing the app, and it holds the
/// narrow [AgentHomeStorage] port rather than the app's control-plane storage.
@immutable
class CliBootstrap {
  const CliBootstrap(this._entries, {required this.storage});

  final Map<String, CliBootstrapEntry> _entries;

  /// Home plane threaded into capabilities (headless provisioning, provider
  /// credential actions, …). Required by design so a miswired registry cannot
  /// compile.
  final AgentHomeStorage storage;

  /// Returns the [CliBootstrapEntry] for [cli] cast to [T], or `null`.
  T? entry<T extends CliBootstrapEntry>(AgentIdentityRef cli) {
    final e = _entries[cli.value];
    return e is T ? e : null;
  }
}
