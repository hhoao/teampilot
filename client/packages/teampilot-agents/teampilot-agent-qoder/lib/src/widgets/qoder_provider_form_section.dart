import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../qoder_flavor.dart';

/// Qoder-only provider fields: reasoning effort and context window.
class QoderProviderFormSection extends StatefulWidget {
  const QoderProviderFormSection({
    required this.flavor,
    required this.effort,
    required this.contextWindow,
    required this.defaultModel,
    required this.onEffortChanged,
    required this.onContextWindowChanged,
    required this.effortField,
    required this.advancedOptionsLabel,
    required this.effortLabel,
    required this.contextWindowLabel,
    required this.contextWindowHint,
    super.key,
  });

  final QoderFlavor flavor;
  final String effort;
  final String contextWindow;
  final String defaultModel;
  final ValueChanged<String> onEffortChanged;
  final ValueChanged<String> onContextWindowChanged;
  final Widget effortField;
  final String advancedOptionsLabel;
  final String effortLabel;
  final String contextWindowLabel;
  final String contextWindowHint;

  @override
  State<QoderProviderFormSection> createState() =>
      _QoderProviderFormSectionState();
}

class _QoderProviderFormSectionState extends State<QoderProviderFormSection> {
  late final TextEditingController _contextWindow = TextEditingController(
    text: widget.contextWindow,
  );

  @override
  void didUpdateWidget(QoderProviderFormSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.contextWindow != oldWidget.contextWindow &&
        _contextWindow.text != widget.contextWindow) {
      _contextWindow.text = widget.contextWindow;
    }
  }

  @override
  void dispose() {
    _contextWindow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final styles = TpTextStyles.of(context);
    return Material(
      color: Colors.transparent,
      child: ExpansionTile(
        initiallyExpanded: true,
        tilePadding: EdgeInsets.zero,
        childrenPadding: EdgeInsets.zero,
        title: Text(
          widget.advancedOptionsLabel,
          style: styles.mdSemiboldTightSnug,
        ),
        children: [
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(widget.effortLabel, style: styles.mdSnug),
          ),
          const SizedBox(height: 6),
          widget.effortField,
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(widget.contextWindowLabel, style: styles.mdSnug),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _contextWindow,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(hintText: widget.contextWindowHint),
            onChanged: widget.onContextWindowChanged,
          ),
        ],
      ),
    );
  }
}
