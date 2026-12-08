import 'package:flutter/foundation.dart';

/// The operator's last ACP selection for one seat.
///
/// This is the durable half of the live session: [mode] is the
/// `session/set_mode` id and [config] maps `session/set_config_option` ids to
/// wire values (`'true'` / `'false'` for switches). It is persisted on the
/// session (or the team member binding) whenever the operator changes one, and
/// re-applied on every attach, so a restart never falls back to the agent's
/// own defaults.
@immutable
final class AcpSessionSelection {
  const AcpSessionSelection({
    this.mode = '',
    this.config = const <String, String>{},
  });

  /// Mode id to restore, or '' when the agent's own default applies.
  final String mode;

  /// Config option id → wire value.
  final Map<String, String> config;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpSessionSelection &&
          mode == other.mode &&
          mapEquals(config, other.config);

  @override
  int get hashCode => Object.hash(
    mode,
    Object.hashAll(config.entries.map((e) => Object.hash(e.key, e.value))),
  );

  @override
  String toString() => 'AcpSessionSelection(mode: $mode, config: $config)';
}

/// Persists [AcpSessionSelection] after the operator changes the live session.
///
/// The launch graph owns the write (repository row + tab cache + cubit
/// snapshot); the runtime cubit only reports the new value.
typedef AcpSelectionPersister =
    Future<void> Function({
      required String sessionId,
      required AcpSessionSelection selection,
      String? memberId,
    });
