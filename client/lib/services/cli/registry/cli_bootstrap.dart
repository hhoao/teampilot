import 'package:flutter/foundation.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../storage/home_storage.dart';

/// Marker interface for per-CLI bootstrap entries.
///
/// Each CLI directory may define a concrete entry class holding runtime services
/// (credentials, model catalogs, …) that are injected after the home storage
/// context is ready.
abstract interface class CliBootstrapEntry {}

/// Runtime services wired into [CliToolRegistry] after the home storage
/// context is ready.
///
/// Add a new CLI: create a [CliBootstrapEntry] in the CLI directory and add it
/// to the map in [AppShell]; no changes needed here.
@immutable
class CliBootstrap {
  const CliBootstrap(this._entries, {required this.storage});

  final Map<String, CliBootstrapEntry> _entries;

  /// Home control-plane storage threaded into capabilities (headless
  /// provisioning, provider credential actions, …). Required by design so a
  /// miswired registry cannot compile.
  final HomeStorage storage;

  /// Returns the [CliBootstrapEntry] for [cli] cast to [T], or `null`.
  T? entry<T extends CliBootstrapEntry>(AgentIdentityRef cli) {
    final e = _entries[cli.value];
    return e is T ? e : null;
  }
}
