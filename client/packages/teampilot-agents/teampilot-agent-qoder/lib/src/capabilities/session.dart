import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Qoder session capability: no persistent CLI session to manage (ACP
/// sessions live in the app-owned transcript) + the standard CONFIG_DIR
/// layout, pointed at the config dir by the ACP capability.
final class QoderCliSessionCapability extends NoopCliSessionCapability {
  const QoderCliSessionCapability();
}
