import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'provider/opencode_models_service.dart';

final class OpencodeBootstrapEntry implements CliBootstrapEntry {
  const OpencodeBootstrapEntry({this.modelsService});

  final OpencodeModelsService? modelsService;
}
