import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../pages/home_workspace/workspace/workspace_chat_landing_palette.dart';

/// Removable identity tag in the landing compose toolbar.
class ComposeSelectionTag extends StatelessWidget {
  const ComposeSelectionTag({
    required this.palette,
    required this.icon,
    required this.label,
    required this.clearTooltip,
    required this.onClear,
    super.key,
  });

  final WorkspaceChatLandingPalette palette;
  final IconData icon;
  final String label;
  final String clearTooltip;
  final VoidCallback onClear;

  static const double minHeight = 36;

  @override
  Widget build(BuildContext context) {
    final spacing = context.tpSpacing;
    final icons = context.tpIconSizes;
    final labelStyle = TpTextStyles.of(context).smColored(palette.muted);

    return Material(
      color: palette.chipFill,
      shape: StadiumBorder(side: BorderSide(color: palette.border)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: minHeight),
        child: Padding(
          padding: EdgeInsets.only(
            left: spacing.md,
            top: spacing.xs,
            bottom: spacing.xs,
            right: spacing.xs,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: icons.sm, color: palette.muted),
              SizedBox(width: spacing.xs),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 200),
                child: TpEllipsisText(label, style: labelStyle),
              ),
              SizedBox(width: spacing.xs),
              Tooltip(
                message: clearTooltip,
                child: TpHover(
                  shape: TpPressableShape.circle,
                  width: 28,
                  height: 28,
                  backgroundColor: Colors.transparent,
                  onTap: onClear,
                  child: Icon(
                    Icons.close_rounded,
                    size: icons.sm,
                    color: palette.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
