import 'package:teampilot_common/teampilot_common.dart';

import '../agent_capability.dart';

/// Per-agent declaration of which normalized hook events this agent supports.
/// Replaces the app-side `HookEventCapability.matrix` static keyed map
/// (Spec 10.3). Absent event = unsupported.
final class HookSupportCapability implements AgentCapability {
  const HookSupportCapability(this.supports);

  /// event -> native support info. Declared as a const map literal on the
  /// agent definition (never mutated).
  final Map<HookEvent, HookCliSupport> supports;

  HookCliSupport support(HookEvent event) =>
      supports[event] ?? const HookCliSupport(supported: false);

  HookEvent? eventForNativeName(String nativeEvent) {
    for (final entry in supports.entries) {
      if (entry.value.supported && entry.value.nativeEvent == nativeEvent) {
        return entry.key;
      }
    }
    return null;
  }
}
