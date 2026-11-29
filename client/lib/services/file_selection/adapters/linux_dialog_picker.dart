import 'dart:io';

/// Raised when no usable native file dialog is available on Linux.
///
/// Callers fall back to the in-app file browser instead of silently doing
/// nothing (see [showTpFileSelection]).
class LinuxDialogUnavailable implements Exception {
  const LinuxDialogUnavailable(this.reason);

  final String reason;

  @override
  String toString() => 'LinuxDialogUnavailable: $reason';
}

/// Environment variables an AppImage (or similar bundle) injects into the
/// process.
///
/// They point at libraries shipped with the bundle, so host tools spawned from
/// the app (zenity/kdialog) load the wrong libcrypto/libstdc++ and die before
/// showing a dialog — e.g. `OPENSSL_3.3.0 not found`. Child processes must not
/// inherit them.
const _bundleEnvKeys = <String>[
  'LD_LIBRARY_PATH',
  'LD_PRELOAD',
  'LD_AUDIT',
  'GTK_PATH',
  'GTK_EXE_PREFIX',
  'GTK_DATA_PREFIX',
  'GIO_MODULE_DIR',
  'GDK_PIXBUF_MODULE_FILE',
  'PYTHONHOME',
  'PYTHONPATH',
];

/// Matches loader failures so an exit code 1 can be told apart from "cancel".
final _loaderFailurePattern = RegExp(
  r'not found|error while loading|cannot open shared object|symbol lookup',
  caseSensitive: false,
);

Map<String, String> _sanitizedEnvironment() {
  final env = Map<String, String>.from(Platform.environment);
  for (final key in _bundleEnvKeys) {
    env.remove(key);
  }
  return env;
}

/// Native file/directory dialogs on Linux via zenity, kdialog or qarma.
///
/// Unlike `file_picker`, the dialog is spawned with a sanitized environment so
/// AppImage/deb bundles keep working.
class LinuxDialogPicker {
  const LinuxDialogPicker();

  static const _tools = <String>['zenity', 'kdialog', 'qarma'];

  /// Returns absolute paths, an empty list when the user cancelled.
  Future<List<String>> pickFiles({
    required bool allowMultiple,
    String? title,
    String? initialDirectory,
    List<String>? allowedExtensions,
  }) async {
    final startDir = _startDirectory(initialDirectory);
    final tool = await _resolveTool();
    final args = switch (tool) {
      'zenity' || 'qarma' => _zenityFileArgs(
        allowMultiple: allowMultiple,
        title: title,
        initialDirectory: startDir,
        allowedExtensions: allowedExtensions,
      ),
      _ => _kdialogFileArgs(
        allowMultiple: allowMultiple,
        title: title,
        initialDirectory: startDir,
        allowedExtensions: allowedExtensions,
      ),
    };
    final output = await _run(tool, args);
    if (output == null) return const [];
    return output
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList(growable: false);
  }

  /// Returns the directory path, or null when the user cancelled.
  Future<String?> pickDirectory({
    String? title,
    String? initialDirectory,
  }) async {
    final startDir = _startDirectory(initialDirectory);
    final tool = await _resolveTool();
    final args = switch (tool) {
      'zenity' || 'qarma' => <String>[
        '--file-selection',
        '--directory',
        '--modal',
        if (title != null && title.isNotEmpty) '--title=$title',
        '--filename=$startDir/',
      ],
      _ => <String>[
        if (title != null && title.isNotEmpty) ...['--title', title],
        '--getexistingdirectory',
        startDir,
      ],
    };
    final output = await _run(tool, args);
    if (output == null) return null;
    final path = output.trim();
    return path.isEmpty ? null : path;
  }

  /// Bundles run from a temporary mount; never start browsing there.
  String _startDirectory(String? initialDirectory) {
    if (initialDirectory != null && initialDirectory.isNotEmpty) {
      return initialDirectory;
    }
    final home = Platform.environment['HOME'];
    return home == null || home.isEmpty ? '/' : home;
  }

  Future<String> _resolveTool() async {
    for (final tool in _tools) {
      try {
        final probe = await Process.run(
          tool,
          const ['--version'],
          environment: _sanitizedEnvironment(),
          runInShell: false,
        );
        if (probe.exitCode == 0) return tool;
      } on ProcessException {
        continue;
      }
    }
    throw const LinuxDialogUnavailable(
      'zenity, kdialog and qarma are all missing or unusable',
    );
  }

  /// Runs the dialog and returns stdout, or null when the user cancelled.
  Future<String?> _run(String tool, List<String> args) async {
    final ProcessResult result;
    try {
      result = await Process.run(
        tool,
        args,
        environment: _sanitizedEnvironment(),
        runInShell: false,
      );
    } on ProcessException catch (error) {
      throw LinuxDialogUnavailable('failed to start $tool: ${error.message}');
    }
    final stderrText = (result.stderr as String?)?.trim() ?? '';
    if (result.exitCode == 0) return (result.stdout as String?) ?? '';
    if (_loaderFailurePattern.hasMatch(stderrText)) {
      throw LinuxDialogUnavailable('$tool failed: $stderrText');
    }
    return null;
  }

  List<String> _zenityFileArgs({
    required bool allowMultiple,
    String? title,
    String? initialDirectory,
    List<String>? allowedExtensions,
  }) {
    return <String>[
      '--file-selection',
      '--modal',
      if (allowMultiple) ...['--multiple', '--separator=\n'],
      if (title != null && title.isNotEmpty) '--title=$title',
      if (initialDirectory != null && initialDirectory.isNotEmpty)
        '--filename=$initialDirectory/',
      if (allowedExtensions != null && allowedExtensions.isNotEmpty)
        '--file-filter=${_filterLabel(allowedExtensions)}|${_filterPatterns(allowedExtensions)}',
    ];
  }

  List<String> _kdialogFileArgs({
    required bool allowMultiple,
    String? title,
    String? initialDirectory,
    List<String>? allowedExtensions,
  }) {
    final hasFilter = allowedExtensions != null && allowedExtensions.isNotEmpty;
    return <String>[
      if (title != null && title.isNotEmpty) ...['--title', title],
      if (allowMultiple) ...['--multiple', '--separate-output'],
      '--getopenfilename',
      initialDirectory ?? '',
      if (hasFilter)
        '${_filterPatterns(allowedExtensions)}|${_filterLabel(allowedExtensions)}',
    ];
  }

  String _filterLabel(List<String> extensions) =>
      extensions.map((ext) => ext.toUpperCase()).join(', ');

  String _filterPatterns(List<String> extensions) =>
      extensions.map((ext) => '*.${ext.replaceFirst('.', '')}').join(' ');
}
