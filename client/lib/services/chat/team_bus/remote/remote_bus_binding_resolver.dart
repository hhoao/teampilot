import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../cli/registry/agent_ports/app_agent_registry.dart';
import 'remote_bus_mount.dart';

/// Binds remote (ssh) members to an existing tab-owned [RemoteBusMount].
class RemoteBusBindingResolver {
  RemoteBusBindingResolver({AppAgentRegistry? registry})
    : _registry = registry ?? AppAgentRegistry.instance;

  final AppAgentRegistry _registry;

  Future<RemoteBusBinding> bindMember({
    required RemoteBusMount mount,
    required String memberId,
    required AgentIdentityRef cli,
  }) async {
    final longBlocking =
        _registry
            .executionCapability<TeamBehaviorCapability>(cli)
            ?.longBlockingWaitForMessage ??
        true;
    return longBlocking
        ? await mount.bindLongBlockingMember(memberId)
        : await mount.bindHttpMember(memberId);
  }
}
