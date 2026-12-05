import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'remote_bus_mount.dart';

/// Binds remote (ssh) members to an existing tab-owned [RemoteBusMount].
class RemoteBusBindingResolver {
  RemoteBusBindingResolver({required AgentExecutionCapabilities registry})
    : _registry = registry;

  final AgentExecutionCapabilities _registry;

  Future<RemoteBusBinding> bindMember({
    required RemoteBusMount mount,
    required String memberId,
    required AgentId cli,
  }) async {
    final longBlocking =
        _registry
            .capability<TeamBehaviorCapability>(cli)
            ?.longBlockingWaitForMessage ??
        true;
    return longBlocking
        ? await mount.bindLongBlockingMember(memberId)
        : await mount.bindHttpMember(memberId);
  }
}
