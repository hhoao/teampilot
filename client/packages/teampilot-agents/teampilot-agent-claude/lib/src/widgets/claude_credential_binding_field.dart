import 'package:flutter/material.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:shared_ui/shared_ui.dart';

/// Official Claude OAuth: follow global `~/.claude` or use an isolated copy.
class ClaudeCredentialBindingField extends StatelessWidget {
  const ClaudeCredentialBindingField({
    required this.value,
    required this.title,
    required this.linkedLabel,
    required this.isolatedLabel,
    required this.linkedHint,
    required this.isolatedHint,
    this.onChanged,
    super.key,
  });

  final CredentialBindingKind value;
  final String title;
  final String linkedLabel;
  final String isolatedLabel;
  final String linkedHint;
  final String isolatedHint;

  /// When null, the field is read-only (detail view).
  final ValueChanged<CredentialBindingKind>? onChanged;

  static const _items = [
    CredentialBindingKind.linked,
    CredentialBindingKind.isolated,
  ];

  @override
  Widget build(BuildContext context) {
    final styles = TpTextStyles.of(context);
    final readOnly = onChanged == null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: styles.mdSnug),
        const SizedBox(height: 6),
        TpSelect<CredentialBindingKind>(
          items: _items,
          initialItem: value,
          enabled: !readOnly,
          itemLabel: (kind) => switch (kind) {
            CredentialBindingKind.linked =>
              linkedLabel,
            CredentialBindingKind.isolated =>
              l10n.appProvider.claudeCredentialBindingIsolated,
          },
          onChanged: (kind) {
            if (readOnly || kind == null) return;
            onChanged!(kind);
          },
        ),
        const SizedBox(height: 6),
        Text(
          value == CredentialBindingKind.linked
              ? linkedLabelHint
              : l10n.appProvider.claudeCredentialBindingIsolatedHint,
          style: styles.mutedSm,
        ),
      ],
    );
  }
}
