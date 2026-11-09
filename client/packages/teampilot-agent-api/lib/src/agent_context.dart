import 'agent_ports.dart';

/// Injected runtime context passed to each `@TeampilotAgent` constructor.
final class AgentContext {
  AgentContext({required AgentPorts ports}) : ports = _validate(ports);

  final AgentPorts ports;

  static AgentPorts _validate(AgentPorts ports) {
    final missing = ports.missing();
    if (missing.isNotEmpty) {
      throw StateError('Missing agent ports: ${missing.join(', ')}');
    }
    return ports;
  }
}
