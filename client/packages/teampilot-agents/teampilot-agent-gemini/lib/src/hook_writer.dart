import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// Gemini has no native hook config surface in this phase; render is a no-op
/// and no events are claimed.
final class GeminiHookWriter
    with BusProtocolHookDefaults
    implements HookCapability {
  const GeminiHookWriter();

  @override
  String? nativeEvent(HookEvent event) => null;

  @override
  bool get supportsMatcher => false;

  @override
  bool get supportsHttp => false;

  @override
  bool get supportsPolicy => false;

  @override
  bool supportsEvent(HookEvent event) => false;

  @override
  HookWriteResult render({
    required List<HookEntry> entries,
    required HookRenderContext ctx,
  }) => const HookWriteResult();
}
