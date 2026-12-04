import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../utils/logging/logger_utils.dart';
import 'teampilot_file_selection_deps.dart';

/// Opens local file/directory selection and returns absolute paths.
///
/// On desktop the native dialog is tried first; when it is missing or broken
/// (a Linux bundle whose zenity/kdialog cannot start) the in-app browser is
/// used instead, so attachment never fails silently.
///
/// SSH remote directory browsing stays on [RemoteDirectoryBrowserDialog].
Future<List<String>?> showLocalFileSelection(
  BuildContext context, {
  TpFileSelectionOptions options = const TpFileSelectionOptions(),
  TpFileSelectionDeps? deps,
}) async {
  final effectiveDeps = deps ?? teampilotFileSelectionDeps();
  List<TpPickedEntry>? picked;
  try {
    picked = await showTpFileSelection(
      context: context,
      deps: effectiveDeps,
      options: options,
    );
  } on Object catch (error) {
    AppLogger.instance.w(
      '[file-selection] native dialog failed; using the in-app browser',
      error: error,
    );
    if (!context.mounted) return null;
    picked = await showTpFileSelection(
      context: context,
      deps: _withoutDesktopPicker(effectiveDeps),
      options: options,
    );
  }
  if (picked == null) {
    return null;
  }
  return picked.map((entry) => entry.path).toList(growable: false);
}

/// Same deps with the native picker removed, so [showTpFileSelection] pushes
/// the in-app browser.
TpFileSelectionDeps _withoutDesktopPicker(TpFileSelectionDeps deps) {
  return TpFileSelectionDeps(
    filesystem: deps.filesystem,
    permission: deps.permission,
    gallery: deps.gallery,
    preview: deps.preview,
    strings: deps.strings,
    isDesktop: deps.isDesktop,
  );
}
