import 'dart:io';

import 'package:file_picker/file_picker.dart' as fp;
import 'package:path/path.dart' as p;
import 'package:shared_ui/shared_ui.dart';

import '../../../utils/logging/logger_utils.dart';
import 'linux_dialog_picker.dart';

/// Native OS file/directory dialogs.
///
/// Linux goes through [LinuxDialogPicker] instead of `file_picker`: its
/// zenity/kdialog child processes inherit the app environment, which breaks
/// inside an AppImage (bundled libcrypto shadows the host one, so the dialog
/// dies before showing). Everything else keeps `file_picker`.
class TeamPilotDesktopPickerPort implements TpDesktopPickerPort {
  const TeamPilotDesktopPickerPort();

  static const _linux = LinuxDialogPicker();

  @override
  Future<List<TpPickedEntry>?> pickFiles({
    bool allowMultiple = false,
    List<String>? allowedExtensions,
    String? dialogTitle,
    String? initialDirectory,
    int? maxSelectionCount,
  }) async {
    final initial = _resolveInitialDirectory(initialDirectory);
    if (Platform.isLinux) {
      final paths = await _pickLinuxFiles(
        allowMultiple: allowMultiple,
        allowedExtensions: allowedExtensions,
        dialogTitle: dialogTitle,
        initialDirectory: initial,
      );
      if (paths.isEmpty) return null;
      var entries = [
        for (final path in paths)
          TpPickedEntry(
            path: path,
            kind: TpPickedKind.file,
            displayName: p.basename(path),
          ),
      ];
      if (maxSelectionCount != null && entries.length > maxSelectionCount) {
        entries = entries.take(maxSelectionCount).toList(growable: false);
      }
      return entries;
    }

    final (type, extensions) = _resolveFileType(allowedExtensions);

    final result = await fp.FilePicker.platform.pickFiles(
      dialogTitle: dialogTitle,
      initialDirectory: initial,
      type: type,
      allowedExtensions: extensions,
      allowMultiple: allowMultiple,
      lockParentWindow: true,
    );

    if (result == null || result.files.isEmpty) {
      return null;
    }

    var entries = result.files
        .where((file) => file.path != null)
        .map(
          (file) => TpPickedEntry(
            path: file.path!,
            kind: TpPickedKind.file,
            displayName: file.name,
          ),
        )
        .toList();

    if (maxSelectionCount != null && entries.length > maxSelectionCount) {
      entries = entries.take(maxSelectionCount).toList();
    }

    return entries;
  }

  @override
  Future<List<TpPickedEntry>?> pickDirectory({
    String? dialogTitle,
    String? initialDirectory,
  }) async {
    final initial = _resolveInitialDirectory(initialDirectory);
    if (Platform.isLinux) {
      final path = await _pickLinuxDirectory(
        dialogTitle: dialogTitle,
        initialDirectory: initial,
      );
      if (path == null) return null;
      return [TpPickedEntry(path: path, kind: TpPickedKind.directory)];
    }

    final path = await fp.FilePicker.platform.getDirectoryPath(
      dialogTitle: dialogTitle,
      initialDirectory: initial,
      lockParentWindow: true,
    );
    if (path == null) {
      return null;
    }
    return [TpPickedEntry(path: path, kind: TpPickedKind.directory)];
  }

  Future<List<String>> _pickLinuxFiles({
    required bool allowMultiple,
    required List<String>? allowedExtensions,
    required String? dialogTitle,
    required String? initialDirectory,
  }) async {
    try {
      return await _linux.pickFiles(
        allowMultiple: allowMultiple,
        title: dialogTitle,
        initialDirectory: initialDirectory,
        allowedExtensions: allowedExtensions,
      );
    } on LinuxDialogUnavailable catch (error) {
      AppLogger.instance.w(
        '[file-picker] native dialog unavailable',
        error: error,
      );
      rethrow;
    }
  }

  Future<String?> _pickLinuxDirectory({
    required String? dialogTitle,
    required String? initialDirectory,
  }) async {
    try {
      return await _linux.pickDirectory(
        title: dialogTitle,
        initialDirectory: initialDirectory,
      );
    } on LinuxDialogUnavailable catch (error) {
      AppLogger.instance.w(
        '[file-picker] native dialog unavailable',
        error: error,
      );
      rethrow;
    }
  }

  static String? _resolveInitialDirectory(String? path) {
    if (path == null || path.isEmpty) {
      return null;
    }
    final dir = Directory(path);
    if (dir.existsSync()) {
      return dir.path;
    }
    final parent = dir.parent;
    if (parent.existsSync()) {
      return parent.path;
    }
    return null;
  }

  static (fp.FileType, List<String>?) _resolveFileType(
    List<String>? allowedExtensions,
  ) {
    if (allowedExtensions == null || allowedExtensions.isEmpty) {
      return (fp.FileType.any, null);
    }

    final normalized = allowedExtensions
        .map((ext) => ext.toLowerCase().replaceFirst('.', ''))
        .toList();

    return (fp.FileType.custom, normalized);
  }
}
