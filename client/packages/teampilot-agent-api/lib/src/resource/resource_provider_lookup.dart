import 'package:teampilot_common/agent_id.dart';

/// The registry slice ResourceProviderSet needs.
///
/// The app's CliToolRegistry implements it, so call sites keep passing a
/// registry while the composition logic lives in api.
abstract interface class ResourceProviderLookup {
  Iterable<T> providersOf<T>(AgentIdentityRef id);
}
