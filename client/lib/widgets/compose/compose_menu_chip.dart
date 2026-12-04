import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../pages/home_workspace/workspace/workspace_chat_landing_palette.dart';
import 'compose_model_preset_chip.dart';

/// Popover menu chip matching landing compose toolbar visuals.
class ComposeMenuChip extends StatefulWidget {
  const ComposeMenuChip({
    required this.palette,
    required this.icon,
    required this.label,
    required this.specs,
    required this.onSelected,
    this.leading,
    this.minWidth = 200,
    super.key,
  });

  final WorkspaceChatLandingPalette palette;
  final IconData icon;
  final String label;
  final List<TpActionMenuSpec> specs;
  final ValueChanged<Object?> onSelected;
  final Widget? leading;
  final double minWidth;

  @override
  State<ComposeMenuChip> createState() => _ComposeMenuChipState();
}

class _ComposeMenuChipState extends State<ComposeMenuChip> {
  VoidCallback? _pendingSelection;

  @override
  Widget build(BuildContext context) {
    return TpActionMenuIconAnchor(
      minWidth: widget.minWidth,
      onClosed: () {
        final pending = _pendingSelection;
        _pendingSelection = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) pending?.call();
        });
      },
      triggerBuilder: (context, controller) => ComposeToolbarChip(
        palette: widget.palette,
        icon: widget.icon,
        leading: widget.leading,
        label: widget.label,
        onTap: () {
          if (controller.isOpen) {
            controller.close();
          } else {
            controller.open();
          }
        },
      ),
      buildMenuChildren: (context, controller) => buildTpActionMenuChildren(
        context: context,
        specs: widget.specs,
        menuController: controller,
        onSelect: (value) {
          if (value == ComposeModelPresetChipAction.configureProviders) {
            _pendingSelection = () => widget.onSelected(value);
            controller.close();
            return;
          }
          // The refresh row is an action, not a selection: its work already
          // ran through `onAction`, and it must keep the menu open so the
          // spinner/refresh state stays visible.
          if (value is CascadeModelRefreshRequest) return;
          controller.close();
          widget.onSelected(value);
        },
      ),
    );
  }
}

/// Square icon trigger (soft-rounded) that opens a [TpActionMenuSpec] popover.
///
/// Used for the compose "add" menu: attach files plus the folded selectors.
class ComposeMenuIconChip extends StatelessWidget {
  const ComposeMenuIconChip({
    required this.palette,
    required this.icon,
    required this.specs,
    required this.onSelected,
    this.tooltip,
    this.enabled = true,
    this.minWidth = 220,
    super.key,
  });

  final WorkspaceChatLandingPalette palette;
  final IconData icon;
  final List<TpActionMenuSpec> specs;
  final ValueChanged<Object?> onSelected;
  final String? tooltip;
  final bool enabled;
  final double minWidth;

  static const double size = 36;

  @override
  Widget build(BuildContext context) {
    final icons = context.tpIconSizes;
    final color = enabled ? palette.muted : palette.disabled;

    Widget trigger(TpActionMenuController controller) {
      final button = TpHover(
        shape: TpPressableShape.rounded,
        width: size,
        height: size,
        backgroundColor: palette.chipFill,
        border: Border.all(color: palette.border),
        enabled: enabled,
        onTap: () => controller.isOpen ? controller.close() : controller.open(),
        child: Center(
          child: Icon(icon, size: icons.md, color: color),
        ),
      );
      final label = tooltip;
      return label == null || label.isEmpty
          ? button
          : Tooltip(message: label, child: button);
    }

    return TpActionMenuIconAnchor(
      minWidth: minWidth,
      triggerBuilder: (context, controller) => trigger(controller),
      buildMenuChildren: (context, controller) => buildTpActionMenuChildren(
        context: context,
        specs: specs,
        menuController: controller,
        onSelect: onSelected,
      ),
    );
  }
}

/// Stadium chip trigger used by [ComposeMenuChip].

class ComposeToolbarChip extends StatelessWidget {
  const ComposeToolbarChip({
    required this.palette,
    required this.icon,
    required this.label,
    this.leading,
    this.onTap,
    this.labelMaxWidth = 200,
    super.key,
  });

  final WorkspaceChatLandingPalette palette;
  final IconData icon;
  final String label;
  final Widget? leading;
  final VoidCallback? onTap;
  final double labelMaxWidth;

  static const double minHeight = 36;

  @override
  Widget build(BuildContext context) {
    final spacing = context.tpSpacing;
    final icons = context.tpIconSizes;
    final labelStyle = TpTextStyles.of(context).smColored(palette.muted);

    return TpHover(
      backgroundColor: palette.chipFill,
      shape: TpPressableShape.stadium,
      border: Border.all(color: palette.border),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: minHeight),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: spacing.md,
            vertical: spacing.sm,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              leading ?? Icon(icon, size: icons.sm, color: palette.muted),
              SizedBox(width: spacing.xs),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: labelMaxWidth),
                child: TpEllipsisText(label, style: labelStyle),
              ),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: icons.md,
                color: palette.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
