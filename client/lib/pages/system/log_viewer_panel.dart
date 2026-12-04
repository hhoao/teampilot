import 'dart:async';
import 'package:shared_ui/shared_ui.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:path/path.dart' as p;
import '../../widgets/app_toast/app_toast.dart';

import '../../l10n/l10n_extensions.dart';
import '../../repositories/app_settings_repository.dart';
import '../../services/acp/acp_frame_logger.dart';
import '../../services/storage/app_paths.dart';
import '../../utils/debounce/debounce.dart';
import '../../utils/logging/logger_utils.dart';
import 'log_viewer_content.dart';
import 'log_viewer_filter.dart';
import 'log_viewer_toolbar.dart';

class LogViewerPanel extends StatefulWidget {
  const LogViewerPanel({this.useSurfaceCard = true, super.key});

  /// When false, skips the outer settings card (e.g. inside [showLogViewerDialog]).
  final bool useSurfaceCard;

  @override
  State<LogViewerPanel> createState() => LogViewerPanelState();
}

class LogViewerPanelState extends State<LogViewerPanel> {
  static const _pageSize = 500;

  List<String> _logFiles = [];
  List<String> _rawLines = [];
  List<String> _filteredLinesCache = [];
  List<String> _displayedLines = [];
  String? _selectedFile;

  bool _loading = true;
  bool _wrapLines = true;
  bool _reverseOrder = true;
  bool _compactView = true;
  bool _acpFramesEnabled = AcpFrameLogger.mirrorEnabled;
  String _searchText = '';
  String _selectedLevel = 'ALL';
  int _filteredLineCount = 0;
  int _loadGeneration = 0;

  final _searchController = TextEditingController();
  final _scrollController = ScrollController();
  int _currentPage = 0;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    try {
      final root = AppPathsBootstrapper.current.basePath;
      await AppLogger.instance.ensureFileLogging(root);
    } on Object {
      // Still try listing any files already on disk.
    }
    if (!mounted) return;
    await _syncAcpFrameLogSetting();
    if (!mounted) return;
    await _loadLogFiles();
  }

  /// Reflects the persisted ACP frame-log setting in this panel and in the
  /// process-wide [AcpFrameLogger.mirrorEnabled] switch.
  ///
  /// The repository is optional: the fatal-startup log viewer renders this
  /// panel without the app's provider tree.
  Future<void> _syncAcpFrameLogSetting() async {
    final repository = context.read<AppSettingsRepository?>();
    if (repository != null) {
      AcpFrameLogger.mirrorEnabled = AcpFrameLogger.resolveEnabled(
        await repository.loadAcpFrameLogEnabled(),
      );
    }
    if (!mounted) return;
    setState(() => _acpFramesEnabled = AcpFrameLogger.mirrorEnabled);
  }

  Future<void> _onAcpFramesChanged(bool enabled) async {
    final resolved = AcpFrameLogger.resolveEnabled(enabled);
    setState(() => _acpFramesEnabled = resolved);
    AcpFrameLogger.mirrorEnabled = resolved;
    await context.read<AppSettingsRepository?>()?.saveAcpFrameLogEnabled(
      enabled,
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_loading) return;
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent * 0.85) {
      _loadMoreLines();
    }
  }

  Future<void> _loadLogFiles() async {
    final generation = ++_loadGeneration;
    if (!mounted) return;
    setState(() => _loading = true);
    final l10n = context.l10n;
    try {
      final root = AppPathsBootstrapper.current.basePath;
      final files = await AppLogger.instance.getLogFiles(
        appDataRoot: root,
        level: appLogLevelFromViewerLabel(_selectedLevel),
      );
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _logFiles = files;
      });
      if (files.isNotEmpty) {
        await _loadLogContent(files.first);
        if (!mounted || generation != _loadGeneration) return;
      } else {
        setState(() {
          _rawLines = [];
          _displayedLines = [];
          _selectedFile = null;
        });
      }
    } on Object catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _rawLines = [l10n.log.viewerLoadFilesFailed(error: '$e')];
        _displayedLines = _rawLines;
      });
    } finally {
      if (generation == _loadGeneration && mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _loadLogContent(String filePath) async {
    final generation = ++_loadGeneration;
    if (!mounted) return;
    setState(() {
      _loading = true;
      _selectedFile = filePath;
      _currentPage = 0;
      _rawLines = [];
      _displayedLines = [];
    });

    final l10n = context.l10n;
    try {
      final lines = await AppLogger.instance.readLogFileLines(filePath);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _rawLines = _reverseOrder ? lines.reversed.toList() : lines;
      });
      _applyFilters();
    } on Object catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _rawLines = [l10n.log.viewerReadFailed(error: '$e')];
        _displayedLines = _rawLines;
      });
    } finally {
      if (generation == _loadGeneration && mounted) {
        setState(() => _loading = false);
      }
    }
  }

  List<String> _filteredLines() {
    return filterLogLines(
      rawLines: _rawLines,
      compactView: _compactView,
      searchText: _searchText,
    );
  }

  void _applyFilters() {
    final filtered = _filteredLines();
    setState(() {
      _filteredLinesCache = filtered;
      _filteredLineCount = filtered.length;
      _currentPage = 0;
      _displayedLines = filtered.take(_pageSize).toList();
    });
  }

  void _loadMoreLines() {
    final nextPage = _currentPage + 1;
    final start = nextPage * _pageSize;
    if (start >= _filteredLinesCache.length) return;

    final end = (start + _pageSize).clamp(0, _filteredLinesCache.length);
    setState(() {
      _displayedLines.addAll(_filteredLinesCache.sublist(start, end));
      _currentPage = nextPage;
    });
  }

  Future<void> _copyLogPath() async {
    final path = _selectedFile ?? AppLogger.instance.currentLogFilePath;
    if (path == null) return;
    await Clipboard.setData(ClipboardData(text: path));
    if (!mounted) return;
    AppToast.show(
      context,
      message: context.l10n.log.viewerPathCopied(name: p.basename(path)),
      variant: TpToastVariant.success,
    );
  }

  Future<void> _copyAllLogs() async {
    if (_filteredLinesCache.isEmpty) return;
    await Clipboard.setData(
      ClipboardData(text: _filteredLinesCache.join('\n')),
    );
    if (!mounted) return;
    AppToast.show(
      context,
      message: context.l10n.log.viewerAllCopied,
      variant: TpToastVariant.success,
    );
  }

  Future<void> _clearOldLogs() async {
    final l10n = context.l10n;
    try {
      await AppLogger.instance.clearOldLogs();
      await _loadLogFiles();
      if (!mounted) return;
      AppToast.show(
        context,
        message: l10n.log.viewerClearDone,
        variant: TpToastVariant.success,
      );
    } on Object catch (e) {
      if (!mounted) return;
      AppToast.show(
        context,
        message: l10n.log.viewerClearFailed(error: '$e'),
        variant: TpToastVariant.error,
      );
    }
  }

  void _onSearchChanged(String value) {
    setState(() => _searchText = value);
    Debounces.debounce(
      'log_search',
      const Duration(milliseconds: 400),
      _applyFilters,
    );
  }

  Future<void> _onReverseOrderChanged(bool reverseOrder) async {
    setState(() => _reverseOrder = reverseOrder);
    final file = _selectedFile;
    if (file != null) await _loadLogContent(file);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final showPending =
        !AppLogger.instance.getFileLoggerInitialized() && _logFiles.isEmpty;
    final showToolbar = !showPending && _logFiles.isNotEmpty;

    final panel = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showToolbar) ...[
          LogViewerToolbar(
            logFiles: _logFiles,
            selectedFile: _selectedFile,
            searchController: _searchController,
            selectedLevel: _selectedLevel,
            compactView: _compactView,
            wrapLines: _wrapLines,
            reverseOrder: _reverseOrder,
            acpFramesEnabled: _acpFramesEnabled,
            lineCount: _filteredLineCount,
            onFileSelected: (path) => unawaited(_loadLogContent(path)),
            onSearchChanged: _onSearchChanged,
            onLevelChanged: (level) {
              setState(() {
                _selectedLevel = level;
                _logFiles = [];
                _displayedLines = [];
                _rawLines = [];
                _selectedFile = null;
                _filteredLinesCache = [];
                _filteredLineCount = 0;
              });
              unawaited(_loadLogFiles());
            },
            onCompactViewChanged: (value) {
              setState(() => _compactView = value);
              _applyFilters();
            },
            onWrapLinesChanged: (value) => setState(() => _wrapLines = value),
            onAcpFramesChanged: (value) =>
                unawaited(_onAcpFramesChanged(value)),
            onRefresh: _loadLogFiles,
            onCopyPath: _copyLogPath,
            onCopyAll: _copyAllLogs,
            onClearOld: _clearOldLogs,
            onReverseOrderChanged: (value) =>
                unawaited(_onReverseOrderChanged(value)),
          ),
          if (_loading)
            LinearProgressIndicator(
              minHeight: 2,
              color: cs.primary,
              backgroundColor: cs.surfaceContainerHighest,
            ),
        ],
        Expanded(
          child: LogViewerBody(
            logFiles: _logFiles,
            loading: _loading,
            displayedLines: _displayedLines,
            wrapLines: _wrapLines,
            scrollController: _scrollController,
          ),
        ),
      ],
    );

    if (!widget.useSurfaceCard) {
      return panel;
    }

    return TpCard.outlined(child: panel);
  }
}
