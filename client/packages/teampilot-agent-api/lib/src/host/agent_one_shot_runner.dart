import 'host_run_request.dart';
import 'host_run_result.dart';

/// Runs a short-lived command on a host plane (native / WSL / SSH).
///
/// The app's `HostOneShotRunner` implements this, so a host runner can be
/// handed to a package capability without exposing the app's host layer.
abstract interface class AgentOneShotRunner {
  Future<HostRunResult> run(HostRunRequest request);
}
