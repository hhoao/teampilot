import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Stable id for the current CLI update plane.
///
/// Local work uses the local target; remote work uses the Termux default target
/// or the bound SSH profile. A remote SSH plane without a profile is unbound so
/// the host can still render an (empty) result without probing.
String cliUpdatePlaneIdFor({
  required bool isRemote,
  required bool isTermux,
  required String? sshProfileId,
}) {
  if (!isRemote) return RuntimeTarget.localId;
  if (isTermux) return RuntimeTarget.termuxDefaultId;
  final id = sshProfileId?.trim() ?? '';
  return id.isEmpty ? 'remote:unbound' : 'ssh:$id';
}
