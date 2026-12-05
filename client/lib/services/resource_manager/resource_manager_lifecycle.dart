/// Kill routing for Resource Manager leaf bindings.
///
/// Chat leaves must use [disconnectMemberShell] (sessionId + memberId). Do not
/// call active-tab `ChatCubit.disconnectSession()` — that only targets the
/// selected member of the active chat tab.
///
/// ACP leaves use [closeAcpSeat] (same id pair): the runtime has no PTY shell,
/// so it routes to the seat-reclaim path that closes the cubit and kills the
/// agent process. When [closeAcpSeat] is omitted the ACP key is a no-op.
///
/// Hosted services use [stopHostedService]; the terminal resource service
/// chooses between a declared stop command and killing the recorded pid.
Future<void> killResourceManagerBinding({
  required String bindingKey,
  required Future<void> Function(String sessionId, String memberId)
  disconnectMemberShell,
  required Future<void> Function(String workspaceId, String entryId)
  killWorkspaceShell,
  Future<void> Function(String sessionId, String memberId)? closeAcpSeat,
  Future<void> Function(String serviceId)? stopHostedService,
}) async {
  if (bindingKey.startsWith('service:')) {
    final serviceId = bindingKey.substring('service:'.length);
    if (serviceId.isEmpty) return;
    await stopHostedService?.call(serviceId);
    return;
  }

  if (bindingKey.startsWith('chat:')) {
    final rest = bindingKey.substring('chat:'.length);
    final sep = rest.indexOf(':');
    if (sep <= 0 || sep >= rest.length - 1) return;
    final sessionId = rest.substring(0, sep);
    final memberId = rest.substring(sep + 1);
    await disconnectMemberShell(sessionId, memberId);
    return;
  }

  if (bindingKey.startsWith('acp:')) {
    final rest = bindingKey.substring('acp:'.length);
    final sep = rest.indexOf(':');
    if (sep <= 0 || sep >= rest.length - 1) return;
    final sessionId = rest.substring(0, sep);
    final memberId = rest.substring(sep + 1);
    await closeAcpSeat?.call(sessionId, memberId);
    return;
  }

  if (bindingKey.startsWith('shell:')) {
    final rest = bindingKey.substring('shell:'.length);
    final sep = rest.indexOf(':');
    if (sep <= 0 || sep >= rest.length - 1) return;
    final workspaceId = rest.substring(0, sep);
    final entryId = rest.substring(sep + 1);
    await killWorkspaceShell(workspaceId, entryId);
  }
}
