import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';
import 'app_toast/app_toast.dart';

import '../l10n/l10n_extensions.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../models/workspace_folder.dart';
import '../models/workspace_topology.dart';
import '../services/storage/home_target_controller.dart';
import '../services/storage/home_storage.dart';
import '../services/storage/work_target_canonicalizer.dart';
import '../utils/workspace/workspace_path_picker.dart';
import '../utils/workspace/workspace_path_utils.dart';
import 'workspace_folder_directory_row.dart';

/// Hint copy for the workspace folders settings section.
String workspaceFoldersEditorHint(
  AppLocalizations l10n, {
  required bool lockTargets,
}) {
  if (lockTargets) {
    return l10n.workspace.foldersPersonalTargetsLockedHint;
  }
  return l10n.workspace.foldersEditorHint;
}

/// Edits a workspace's [WorkspaceFolder] list grouped by machine.
class WorkspaceFoldersEditor extends StatefulWidget {
  const WorkspaceFoldersEditor({
    required this.folders,
    required this.onChanged,
    this.enabled = true,
    this.lockTargets = false,
    this.deadTargetIds = const {},
    this.onRemapDeadTarget,
    super.key,
  });

  final List<WorkspaceFolder> folders;
  final ValueChanged<List<WorkspaceFolder>> onChanged;
  final bool enabled;

  /// When true, folder [targetId] is read-only (e.g. personal launch identity).
  final bool lockTargets;

  /// Target ids with no live runtime (e.g. deleted SSH profile).
  final Set<String> deadTargetIds;

  /// Remap [fromTargetId] to another machine without changing folder paths.
  final ValueChanged<String>? onRemapDeadTarget;

  @override
  State<WorkspaceFoldersEditor> createState() => _WorkspaceFoldersEditorState();
}

class _FolderGroupEntry {
  const _FolderGroupEntry({required this.index, required this.folder});

  final int index;
  final WorkspaceFolder folder;
}

class _TargetFolderGroup {
  const _TargetFolderGroup({required this.targetId, required this.entries});

  final String targetId;
  final List<_FolderGroupEntry> entries;
}

class _WorkspaceFoldersEditorState extends State<WorkspaceFoldersEditor> {
  bool get _usesPosixPaths => context.read<HomeStorage>().usesPosixPaths;

  late List<WorkspaceFolder> _folders;
  Future<List<RuntimeTarget>>? _targets;
  var _defaultTargetIdInitialized = false;

  @override
  void initState() {
    super.initState();
    _folders = List<WorkspaceFolder>.from(widget.folders);
    _targets = _loadTargets();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_defaultTargetIdInitialized) return;
    _defaultTargetIdInitialized = true;
    final homeDefault = WorkTargetCanonicalizer.defaultFolderTargetId(
      context.read<HomeTargetController>().current,
    );
    if (_folders.length == 1 &&
        _folders.single.path.trim().isEmpty &&
        _folders.single.targetId == WorkspaceFolder.localTargetId &&
        homeDefault != WorkspaceFolder.localTargetId) {
      setState(() {
        _folders = [WorkspaceFolder(path: '', targetId: homeDefault)];
      });
      widget.onChanged(_folders);
    }
  }

  @override
  void didUpdateWidget(covariant WorkspaceFoldersEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.folders != widget.folders) {
      _folders = List<WorkspaceFolder>.from(widget.folders);
    }
  }

  Future<List<RuntimeTarget>> _loadTargets() =>
      context.read<HomeTargetController>().listWorkspaceTargets();

  void _emit(List<WorkspaceFolder> next) {
    setState(() => _folders = next);
    widget.onChanged(next);
  }

  List<_TargetFolderGroup> _groupFolders() {
    final order = <String>[];
    final byTarget = <String, List<_FolderGroupEntry>>{};
    for (var i = 0; i < _folders.length; i++) {
      final folder = _folders[i];
      byTarget
          .putIfAbsent(folder.targetId, () => [])
          .add(_FolderGroupEntry(index: i, folder: folder));
      if (!order.contains(folder.targetId)) {
        order.add(folder.targetId);
      }
    }
    return [
      for (final targetId in order)
        _TargetFolderGroup(targetId: targetId, entries: byTarget[targetId]!),
    ];
  }

  Future<void> _pickPath(int index) async {
    if (!widget.enabled) return;
    final folder = _folders[index];
    final path = await pickWorkspaceDirectoryPath(
      context,
      targetId: folder.targetId,
    );
    if (path == null || path.trim().isEmpty || !mounted) return;
    final trimmed = normalizeWorkspacePath(
      path,
      usesPosixPaths: _usesPosixPaths,
    );
    final dup = _folders.asMap().entries.any(
      (e) =>
          e.key != index &&
          e.value.targetId == folder.targetId &&
          workspacePathsEqual(
            e.value.path,
            trimmed,
            usesPosixPaths: _usesPosixPaths,
          ),
    );
    if (dup) {
      AppToast.show(
        context,
        message: context.l10n.workspace.directoryAlreadyAdded,
        variant: TpToastVariant.warning,
      );
      return;
    }
    final next = [..._folders];
    next[index] = folder.copyWith(path: trimmed);
    _emit(next);
  }

  void _setTargetForRow(int index, String targetId) {
    if (!widget.enabled || _targetsLocked) return;
    final next = [..._folders];
    next[index] = next[index].copyWith(targetId: targetId);
    _emit(next);
  }

  Future<void> _pickTargetForRow(int index) async {
    if (!widget.enabled || _targetsLocked) return;
    final current = _folders[index].targetId;
    final chosen = await _pickTargetDialog(current: current);
    if (chosen != null && chosen != current) {
      _setTargetForRow(index, chosen);
    }
  }

  void _setTargetForGroup(String targetId, String newTargetId) {
    if (!widget.enabled || _targetsLocked || targetId == newTargetId) return;
    _emit([
      for (final f in _folders)
        f.targetId == targetId ? f.copyWith(targetId: newTargetId) : f,
    ]);
  }

  Future<void> _pickTargetForGroup(String targetId) async {
    if (!widget.enabled || _targetsLocked) return;
    final chosen = await _pickTargetDialog(current: targetId);
    if (chosen != null) {
      _setTargetForGroup(targetId, chosen);
    }
  }

  Future<String?> _pickTargetDialog({required String current}) async {
    final targets = await (_targets ?? _loadTargets());
    if (!mounted) return null;
    final targetIds = targets.map((t) => t.id).toSet();
    final l10n = context.l10n;
    return showTpDialog<String>(
      context: context,
      builder: (ctx) => TpDialog(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TpDialogHeader(title: l10n.workspace.foldersPickTarget),
            const SizedBox(height: 16),
            for (final t in targets)
              _WorkspaceFolderTargetTile(
                icon: t.kind == RuntimeKind.ssh
                    ? Icons.cloud_outlined
                    : Icons.computer_outlined,
                label: t.label,
                onTap: () => Navigator.pop(ctx, t.id),
              ),
            if (!targetIds.contains(current))
              _WorkspaceFolderTargetTile(
                icon: Icons.computer_outlined,
                label: current,
                onTap: () => Navigator.pop(ctx, current),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _addFolderOnTarget(String targetId) async {
    if (!widget.enabled) return;
    final path = await pickWorkspaceDirectoryPath(context, targetId: targetId);
    if (path == null || path.trim().isEmpty || !mounted) return;
    final trimmed = normalizeWorkspacePath(
      path,
      usesPosixPaths: _usesPosixPaths,
    );
    if (_folders.any(
      (f) =>
          f.targetId == targetId &&
          workspacePathsEqual(f.path, trimmed, usesPosixPaths: _usesPosixPaths),
    )) {
      return;
    }
    _emit([..._folders, WorkspaceFolder(path: trimmed, targetId: targetId)]);
  }

  /// Removes a single directory row. Refuses to drop the last remaining folder
  /// so the workspace always keeps a primary directory.
  void _removeFolderAt(int index) {
    if (!widget.enabled) return;
    if (_folders.length <= 1) return;
    final next = [..._folders]..removeAt(index);
    _emit(next);
  }

  /// Removes every directory pinned to [targetId]. Refuses if it would empty
  /// the workspace (i.e. no folders remain on any other machine).
  void _removeTarget(String targetId) {
    if (!widget.enabled) return;
    final next = _folders.where((f) => f.targetId != targetId).toList();
    if (next.isEmpty) return;
    _emit(next);
  }

  /// Whether removal controls should be offered given the current folder count.
  bool get _canRemoveFolder => _folders.length > 1;

  bool _canRemoveTarget(String targetId) =>
      _folders.any((f) => f.targetId != targetId);

  List<RuntimeTarget> _unusedTargetCandidates(List<RuntimeTarget> targets) {
    final used = workspaceTargetIds(_folders).toSet();
    return targets.where((t) => !used.contains(t.id)).toList(growable: false);
  }

  Future<void> _addFolderOnAnotherMachine() async {
    if (!widget.enabled || _targetsLocked) return;
    final targets = await (_targets ?? _loadTargets());
    if (!mounted) return;
    final candidates = _unusedTargetCandidates(targets);
    if (candidates.isEmpty) return;
    final chosen = candidates.length == 1
        ? candidates.first
        : await showTpDialog<RuntimeTarget>(
            context: context,
            builder: (ctx) {
              final l10n = context.l10n;
              return TpDialog(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TpDialogHeader(title: l10n.workspace.foldersPickTarget),
                    const SizedBox(height: 16),
                    for (final t in candidates)
                      _WorkspaceFolderTargetTile(
                        icon: t.kind == RuntimeKind.ssh
                            ? Icons.cloud_outlined
                            : Icons.computer_outlined,
                        label: t.label,
                        onTap: () => Navigator.pop(ctx, t),
                      ),
                  ],
                ),
              );
            },
          );
    if (chosen == null || !mounted) return;
    await _addFolderOnTarget(chosen.id);
  }

  bool get _targetsLocked => widget.lockTargets;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final lockTargets = _targetsLocked;
    final groups = _groupFolders();
    final hasDirectory = _folders.any((f) => f.path.trim().isNotEmpty);
    const primaryIndex = 0;

    return FutureBuilder<List<RuntimeTarget>>(
      future: _targets,
      builder: (context, snapshot) {
        final targets = snapshot.data ?? const <RuntimeTarget>[];

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.enabled &&
                !lockTargets &&
                _unusedTargetCandidates(targets).isNotEmpty) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _addFolderOnAnotherMachine,
                  icon: Icon(
                    Icons.add_circle_outline,
                    size: context.tpIconSizes.md,
                  ),
                  label: Text(l10n.workspace.foldersAddOnAnotherMachine),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (!hasDirectory && groups.length == 1)
              _MachineFolderCard(
                targetId: groups.first.targetId,
                targetLabel: workspaceFolderTargetLabel(
                  targets,
                  groups.first.targetId,
                ),
                entries: groups.first.entries,
                targets: targets,
                primaryIndex: primaryIndex,
                enabled: widget.enabled,
                allowRowTargetChange: !lockTargets,
                isDead: widget.deadTargetIds.contains(groups.first.targetId),
                onRemapDeadTarget:
                    widget.enabled &&
                        widget.deadTargetIds.contains(groups.first.targetId)
                    ? widget.onRemapDeadTarget
                    : null,
                targetEditable: !lockTargets,
                onPickTargetForGroup: () =>
                    _pickTargetForGroup(groups.first.targetId),
                onAddDirectory: () => _addFolderOnTarget(groups.first.targetId),
                onPickPath: _pickPath,
                onPickTargetForRow: _pickTargetForRow,
                onRemoveRow: _canRemoveFolder ? _removeFolderAt : null,
                onRemoveTarget: null,
                emptyHint: l10n.homeWorkspace.newWorkspaceDirectoryHint,
              )
            else
              for (final group in groups)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _MachineFolderCard(
                    targetId: group.targetId,
                    targetLabel: workspaceFolderTargetLabel(
                      targets,
                      group.targetId,
                    ),
                    entries: group.entries,
                    targets: targets,
                    primaryIndex: primaryIndex,
                    enabled: widget.enabled,
                    allowRowTargetChange: !lockTargets,
                    isDead: widget.deadTargetIds.contains(group.targetId),
                    onRemapDeadTarget:
                        widget.enabled &&
                            widget.deadTargetIds.contains(group.targetId)
                        ? widget.onRemapDeadTarget
                        : null,
                    targetEditable: !lockTargets,
                    onPickTargetForGroup: () =>
                        _pickTargetForGroup(group.targetId),
                    onAddDirectory: () => _addFolderOnTarget(group.targetId),
                    onPickPath: _pickPath,
                    onPickTargetForRow: _pickTargetForRow,
                    onRemoveRow: _canRemoveFolder ? _removeFolderAt : null,
                    onRemoveTarget: _canRemoveTarget(group.targetId)
                        ? () => _removeTarget(group.targetId)
                        : null,
                  ),
                ),
          ],
        );
      },
    );
  }
}

class _MachineFolderCard extends StatelessWidget {
  const _MachineFolderCard({
    required this.targetId,
    required this.targetLabel,
    required this.entries,
    required this.targets,
    required this.primaryIndex,
    required this.enabled,
    required this.allowRowTargetChange,
    required this.isDead,
    required this.onRemapDeadTarget,
    required this.onAddDirectory,
    required this.onPickPath,
    required this.onPickTargetForRow,
    required this.targetEditable,
    required this.onPickTargetForGroup,
    required this.onRemoveRow,
    required this.onRemoveTarget,
    this.emptyHint,
  });

  final String targetId;
  final String targetLabel;
  final List<_FolderGroupEntry> entries;
  final List<RuntimeTarget> targets;
  final int primaryIndex;
  final bool enabled;
  final bool allowRowTargetChange;
  final bool isDead;
  final ValueChanged<String>? onRemapDeadTarget;
  final VoidCallback onAddDirectory;
  final ValueChanged<int> onPickPath;
  final ValueChanged<int> onPickTargetForRow;
  final bool targetEditable;
  final VoidCallback onPickTargetForGroup;

  /// Removes a single directory row by folder index. Null hides the control
  /// (e.g. when only one directory remains in the workspace).
  final ValueChanged<int>? onRemoveRow;

  /// Removes every directory on this machine. Null hides the control (e.g. when
  /// this is the only machine left).
  final VoidCallback? onRemoveTarget;
  final String? emptyHint;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final styles = TpTextStyles.of(context);
    final listed = entries
        .where((e) => e.folder.path.trim().isNotEmpty)
        .toList();
    final showEmptyHint = listed.isEmpty && emptyHint != null;
    // Header actions flow onto their own line(s) so a long machine label plus
    // several controls never overflow a narrow card.
    final headerActions = <Widget>[
      if (targetEditable && enabled)
        TextButton(
          onPressed: onPickTargetForGroup,
          child: Text(l10n.workspace.foldersChangeTarget),
        ),
      if (isDead) ...[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: cs.errorContainer,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            l10n.workspace.deadTargetBadge,
            style: styles.xsColored(cs.onErrorContainer),
          ),
        ),
        if (onRemapDeadTarget != null)
          TextButton(
            onPressed: () => onRemapDeadTarget!(targetId),
            child: Text(l10n.workspace.deadTargetRemap),
          ),
      ],
      if (enabled)
        TextButton.icon(
          onPressed: onAddDirectory,
          icon: Icon(
            Icons.create_new_folder_outlined,
            size: context.tpIconSizes.sm,
          ),
          label: Text(l10n.addWorkspaceDirectory),
        ),
    ];

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.65)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Icon(
                  workspaceFolderTargetIcon(targetId),
                  size: context.tpIconSizes.md,
                  color: cs.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    targetLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: styles.mdSemiboldColored(cs.onSurface),
                  ),
                ),
                if (enabled && onRemoveTarget != null)
                  TpIconButton(
                    icon: Icons.delete_outline_rounded,
                    onTap: onRemoveTarget,
                    size: TpIconButton.kCompactSize,
                    compact: true,
                    tooltip: l10n.removeWorkspaceMachine,
                    color: cs.onSurfaceVariant,
                  ),
              ],
            ),
            if (headerActions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  runSpacing: 2,
                  children: headerActions,
                ),
              ),
            if (showEmptyHint)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  emptyHint!,
                  style: styles.smColored(
                    cs.onSurfaceVariant.withValues(alpha: 0.85),
                  ),
                ),
              )
            else if (listed.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Column(
                  children: [
                    for (final entry in listed)
                      WorkspaceFolderDirectoryRow(
                        folder: entry.folder,
                        isPrimary: entry.index == primaryIndex,
                        targets: targets,
                        showTarget: false,
                        contentIndent: 0,
                        onPickPath: enabled
                            ? () => onPickPath(entry.index)
                            : null,
                        onPickTarget: enabled && allowRowTargetChange
                            ? () => onPickTargetForRow(entry.index)
                            : null,
                        onRemove: enabled && onRemoveRow != null
                            ? () => onRemoveRow!(entry.index)
                            : null,
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _WorkspaceFolderTargetTile extends StatelessWidget {
  const _WorkspaceFolderTargetTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: context.tpIconSizes.md),
            const SizedBox(width: 12),
            Expanded(child: Text(label)),
          ],
        ),
      ),
    );
  }
}
