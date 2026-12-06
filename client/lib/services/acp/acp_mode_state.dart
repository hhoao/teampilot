part of 'acp_session.dart';

/// One operating mode the agent advertises for the open session.
///
/// ACP exposes modes separately from config options: `session/new` (or
/// `session/load`) returns the list, `current_mode_update` reports switches,
/// and `session/set_mode` changes it. [id] is the wire value, [name] the
/// agent's label.
class AcpModeOption {
  const AcpModeOption({required this.id, required this.name, this.description});

  final String id;
  final String name;
  final String? description;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpModeOption &&
          id == other.id &&
          name == other.name &&
          description == other.description;

  @override
  int get hashCode => Object.hash(id, name, description);
}

/// The agent-advertised mode list for the open ACP session.
///
/// Null when the agent has no modes (many do not). [currentId] is always one of
/// [options] on the wire, but is kept even if the agent sends an unknown id so
/// the chip can still show what the agent believes.
class AcpModeState {
  const AcpModeState({required this.currentId, required this.options});

  /// Currently active mode id.
  final String currentId;

  /// Selectable modes, in the agent's order.
  final List<AcpModeOption> options;

  AcpModeOption? get currentOption {
    for (final option in options) {
      if (option.id == currentId) return option;
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpModeState &&
          currentId == other.currentId &&
          _sameModes(options, other.options);

  @override
  int get hashCode => Object.hash(currentId, Object.hashAll(options));

  static bool _sameModes(List<AcpModeOption> a, List<AcpModeOption> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// The agent's mode state, re-read after `current_mode_update`.
final class AcpModeStateUpdate extends AcpSessionUpdate {
  const AcpModeStateUpdate({required this.state});

  /// The new mode state, or null when the agent no longer advertises modes.
  final AcpModeState? state;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpModeStateUpdate && state == other.state;

  @override
  int get hashCode => state?.hashCode ?? 0;
}

