import 'package:material_ui/material_ui.dart';

import '../../services/diff/diff_decoration_mapper.dart';

/// Solid add/remove hues for small marks that are too thin for a translucent
/// fill to read: the overview ruler ticks and the gutter's +/- signs.
({Color add, Color remove}) diffAnchorsFor(ColorScheme cs) {
  final dark = cs.brightness == Brightness.dark;
  return (
    add: dark ? const Color(0xFF3FB950) : const Color(0xFF1A7F37),
    remove: dark ? const Color(0xFFF85149) : const Color(0xFFCF222E),
  );
}

/// Builds the diff color palette from the active [ColorScheme]. Shared by the
/// side-by-side and unified views.
///
/// Anchors are not taken from [ColorScheme.error]: that red is a pale pink
/// tuned for icon/text contrast, so blending it into a dark surface at low
/// alpha yields a muddy brown. Each brightness gets its own pair of saturated
/// anchors, and the fills sit at a higher alpha so the band still reads as
/// green/red at a glance.
DiffColors diffColorsFor(ColorScheme cs) {
  final dark = cs.brightness == Brightness.dark;
  final anchors = diffAnchorsFor(cs);
  return DiffColors(
    addBand: anchors.add.withValues(alpha: dark ? 0.28 : 0.12),
    addInline: anchors.add.withValues(alpha: dark ? 0.44 : 0.26),
    removeBand: anchors.remove.withValues(alpha: dark ? 0.28 : 0.10),
    removeInline: anchors.remove.withValues(alpha: dark ? 0.44 : 0.24),
    fillerBand: cs.onSurface.withValues(alpha: 0.045),
    ribbonAdd: anchors.add.withValues(alpha: dark ? 0.38 : 0.22),
    ribbonRemove: anchors.remove.withValues(alpha: dark ? 0.38 : 0.20),
    ribbonModify: cs.primary.withValues(alpha: dark ? 0.28 : 0.20),
  );
}
