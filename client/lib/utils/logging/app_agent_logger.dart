import 'package:teampilot_agent_api/ports.dart';

import '../../../../utils/logging/logger.dart';

/// Adapts the app-wide [appLogger] to the [AgentLogger] port so agent-family
/// engines moved into `teampilot-agent-api` keep logging through the host's
/// rotating file log (Spec 1/1B-7, §5.3 host port).
final class AppAgentLogger implements AgentLogger {
  const AppAgentLogger();

  @override
  void debug(String message, {Object? error, StackTrace? stackTrace}) =>
      appLogger.d(message, error: error, stackTrace: stackTrace);

  @override
  void info(String message, {Object? error, StackTrace? stackTrace}) =>
      appLogger.i(message, error: error, stackTrace: stackTrace);

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) =>
      appLogger.w(message, error: error, stackTrace: stackTrace);
}
