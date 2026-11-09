import 'package:flutter/widgets.dart';

/// Agent-provided UI entry points. The app places the returned widget
/// directly in the widget tree and holds no agent-specific widget branches.
abstract interface class AgentUiFactory {
  Widget buildProviderFormSection(BuildContext context);

  Future<bool> showLoginDialog(
    BuildContext context, {
    required String executable,
  });
}
