import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n_extensions.dart';
import '../../widgets/settings/workspace_pane_header.dart';
import '../connect/connect_section.dart';

class ConnectConfigWorkspace extends StatelessWidget {
  const ConnectConfigWorkspace({
    this.showHeading = true,
    bool? isAndroid,
    super.key,
  }) : _isAndroid = isAndroid;

  final bool showHeading;
  final bool? _isAndroid;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final isAndroid = _isAndroid ?? Platform.isAndroid;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showHeading)
          WorkspacePaneHeader(
            title: l10n.connect.settingsTitle,
            subtitle: l10n.connect.settingsSubtitle,
            showSubtitle: true,
          ),
        Expanded(
          child: isAndroid
              ? Center(child: Text(l10n.connect.androidScanHint))
              : const ConnectSection(),
        ),
      ],
    );
  }
}
