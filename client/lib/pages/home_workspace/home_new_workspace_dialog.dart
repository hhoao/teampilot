import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../cubits/chat_cubit.dart';
import '../../models/workspace_folder.dart';
import '../../repositories/launch_profile_repository.dart';
import '../../repositories/session_repository.dart';
import '../../services/storage/home_target_controller.dart';
import '../../services/storage/work_target_canonicalizer.dart';
import 'package:shared_ui/shared_ui.dart';
import '../../widgets/workspace_create_directory_picker.dart';
import '../../l10n/l10n_extensions.dart';

/// Large centered "create workspace" modal launched from the workspace workspaces
/// toolbar.
Future<void> showHomeNewWorkspaceDialog(
  BuildContext context, {
  required ChatCubit chatCubit,
  required SessionRepository repository,
  LaunchProfileRepository? identityRepository,
}) async {
  final result =
      await showDialog<({List<WorkspaceFolder> folders, String display})>(
        context: context,
        builder: (_) => const HomeNewWorkspaceDialog(),
      );
  if (result == null || !context.mounted || result.folders.isEmpty) return;

  final workspaceId = await chatCubit.createWorkspaceWithFirstSession(
    result.folders,
    repository,
    sessionTeamId: '',
    display: result.display,
    allowDuplicate: true,
    identityRepository:
        identityRepository ?? context.read<LaunchProfileRepository>(),
  );
  if (!context.mounted) return;
  context.go('/home-v2/workspace/$workspaceId');
}

class HomeNewWorkspaceDialog extends StatefulWidget {
  const HomeNewWorkspaceDialog({super.key});

  @override
  State<HomeNewWorkspaceDialog> createState() => _HomeNewWorkspaceDialogState();
}

class _HomeNewWorkspaceDialogState extends State<HomeNewWorkspaceDialog> {
  final _formKey = GlobalKey<TpFormState>();
  late final TextEditingController _nameController;
  var _targetId = WorkspaceFolder.localTargetId;
  var _folders = <WorkspaceFolder>[];
  var _targetIdInitialized = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_targetIdInitialized) return;
    _targetIdInitialized = true;
    _targetId = WorkTargetCanonicalizer.defaultFolderTargetId(
      context.read<HomeTargetController>().current,
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  static String _basename(String path) {
    final parts = path.replaceAll(r'\', '/').split('/')
      ..removeWhere((p) => p.isEmpty);
    return parts.isEmpty ? path : parts.last;
  }

  void _onTargetChanged(String next) {
    if (next == _targetId) return;
    setState(() => _targetId = next);
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final valid = _folders.where((f) => f.path.trim().isNotEmpty).toList();
    Navigator.of(context).pop((
      folders: List<WorkspaceFolder>.unmodifiable(valid),
      display: _nameController.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final styles = TpTextStyles.of(context);
    final hasDirectory = _folders.isNotEmpty;
    final firstPath = hasDirectory ? _folders.first.path : '';

    return TpDialog(
      maxWidth: 780,
      child: TpForm(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TpDialogHeader(title: l10n.newWorkspace),
            const SizedBox(height: 8),
            Text(
              l10n.homeWorkspace.newWorkspaceSubtitle,
              textAlign: TextAlign.center,
              style: styles.mdColored(cs.onSurfaceVariant),
            ),
            const SizedBox(height: 28),
            WorkspaceCreateDirectoryPicker(
              targetId: _targetId,
              onTargetChanged: _onTargetChanged,
              folders: _folders,
              onFoldersChanged: (next) => setState(() => _folders = next),
            ),
            const SizedBox(height: 16),
            TpFormField<bool>(
              id: 'folders',
              builder: (_) => const SizedBox.shrink(),
              validator: (_) =>
                  _folders.where((f) => f.path.trim().isNotEmpty).isEmpty
                  ? l10n.workspace.primaryPathRequired
                  : null,
            ),
            WorkspaceCreateNameField(
              controller: _nameController,
              hint: hasDirectory
                  ? _basename(firstPath)
                  : l10n.homeWorkspace.newWorkspaceNameHint,
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 28),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(l10n.cancel),
                ),
                const SizedBox(width: 12),
                FilledButton(
                  onPressed: _submit,
                  child: Text(l10n.homeWorkspace.createWorkspace),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
