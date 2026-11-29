import '../agent_capability.dart';
import '../agent_ports.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

class ProviderImportMirrorResult {
  const ProviderImportMirrorResult({this.added = 0, this.skipped = 0});

  final int added;
  final int skipped;
}

abstract interface class ProviderImportMirrorCapability
    implements AgentCapability {
  AgentId get targetCli;

  Future<ProviderImportMirrorResult> applyImportedRows(
    AppProviderCatalog catalog,
    AgentId sourceCli,
    List<AppProviderConfig> providers,
  );
}
