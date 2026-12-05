import 'package:material_ui/material_ui.dart';

import '../opencode_go_layer.dart';

/// OpenCode-only provider form fields.
///
/// The catalog row is a single "OpenCode" provider; the Go plan is a boolean
/// binding that switches the paid layer on, not a separate provider.
class OpencodeProviderFormSection extends StatelessWidget {
  const OpencodeProviderFormSection({
    required this.subscription,
    required this.onSubscriptionChanged,
    required this.title,
    required this.onLabel,
    required this.offLabel,
    super.key,
  });

  final String subscription;
  final ValueChanged<String> onSubscriptionChanged;
  final String title;
  final String onLabel;
  final String offLabel;

  bool get _goBound => OpencodeGoLayer.isNamespace(subscription);

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      key: const ValueKey('opencode-provider-go-subscription'),
      contentPadding: EdgeInsets.zero,
      value: _goBound,
      onChanged: (value) =>
          onSubscriptionChanged(value ? OpencodeGoLayer.namespace : ''),
      title: Text(title),
      subtitle: Text(
        _goBound ? onLabel : offLabel,
      ),
      secondary: const Icon(Icons.workspace_premium_outlined),
    );
  }
}
