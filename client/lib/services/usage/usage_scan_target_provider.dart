import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Narrow seam so the sync service can be tested without repositories.
abstract interface class UsageScanTargetProvider {
  Future<List<UsageScanContext>> targets();
}
