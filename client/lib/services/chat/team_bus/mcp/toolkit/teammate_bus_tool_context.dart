import '../../artifacts/artifact_transfer_service.dart';
import '../../team_bus.dart';

/// Shared dependencies for teammate-bus MCP tool handlers.
class TeammateBusToolContext {
  const TeammateBusToolContext({
    required this.bus,
    required this.idGenerator,
    this.artifacts,
    this.onEnteredWaitLoop,
    this.allowBlockingWait = true,
  });

  final TeamBus bus;
  final String Function() idGenerator;
  final ArtifactTransferService? artifacts;

  /// Clears the idle-stop fuse when a member enters `wait_for_message`.
  final void Function(String memberId)? onEnteredWaitLoop;

  /// Whether `wait_for_message` is advertised and dispatchable. False in
  /// [MemberLoopMode.read] teams, which use `read_messages` + doorbells only.
  final bool allowBlockingWait;
}
