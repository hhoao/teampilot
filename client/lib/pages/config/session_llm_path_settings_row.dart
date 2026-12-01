import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../cubits/llm_config_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../utils/ui/app_keys.dart';
import '../../utils/debounce/debounce.dart';
import 'session_config_constants.dart';

class SessionLlmConfigPathSettingsRow extends StatefulWidget {
  const SessionLlmConfigPathSettingsRow({super.key});

  @override
  State<SessionLlmConfigPathSettingsRow> createState() =>
      SessionLlmConfigPathSettingsRowState();
}

class SessionLlmConfigPathSettingsRowState
    extends State<SessionLlmConfigPathSettingsRow> {
  late final TextEditingController _textController;
  late final FocusNode _llmPathFocus;
  late final Debouncer _llmPathPersistDebouncer;
  String _lastSyncedOverride = '';

  @override
  void initState() {
    super.initState();
    _llmPathPersistDebouncer = Debouncer(
      tag: 'session_llm_config_path',
      duration: kSessionPathPersistDebounce,
    );
    _llmPathFocus = FocusNode()..addListener(_onLlmPathFocusChanged);
    final initial = context.read<LlmConfigCubit>().state.configPathOverride;
    _textController = TextEditingController(text: initial);
    _lastSyncedOverride = initial;
  }

  @override
  void dispose() {
    _llmPathPersistDebouncer.dispose();
    _llmPathFocus.removeListener(_onLlmPathFocusChanged);
    _llmPathFocus.dispose();
    _textController.dispose();
    super.dispose();
  }

  void _syncFromState(String overrideText) {
    if (overrideText != _lastSyncedOverride) {
      _llmPathPersistDebouncer.cancel();
      _lastSyncedOverride = overrideText;
      _textController.value = TextEditingValue(
        text: overrideText,
        selection: TextSelection.collapsed(offset: overrideText.length),
      );
    }
  }

  Future<void> _pickFile() async {
    final state = context.read<LlmConfigCubit>().state;
    if (state.storageIsRemote) return;

    final l10n = context.l10n;
    final cubit = context.read<LlmConfigCubit>();
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: l10n.llm.configPathPickerTitle,
      type: FileType.custom,
      allowedExtensions: const ['json'],
    );
    final picked = result?.files.single.path;
    if (picked == null) return;
    if (!mounted) return;
    _llmPathPersistDebouncer.cancel();
    _textController.text = picked;
    await cubit.setConfigPath(picked);
  }

  Future<void> _persistLlmConfigPathFromField() async {
    if (!mounted) return;
    final cubit = context.read<LlmConfigCubit>();
    if (cubit.state.isLoading) return;
    final trimmed = _textController.text.trim();
    final stored = cubit.state.configPathOverride.trim();
    if (trimmed == stored) return;
    await cubit.setConfigPath(trimmed.isEmpty ? null : trimmed);
  }

  void _onLlmPathFocusChanged() {
    if (!mounted) return;
    if (!_llmPathFocus.hasFocus) {
      _flushLlmConfigPathPersist();
    }
  }

  void _scheduleDebouncedLlmPathPersist() {
    _llmPathPersistDebouncer(() {
      if (mounted) {
        _persistLlmConfigPathFromField();
      }
    });
  }

  void _flushLlmConfigPathPersist() {
    if (!mounted) return;
    _llmPathPersistDebouncer.cancel();
    _persistLlmConfigPathFromField();
  }

  Future<void> _reset() async {
    _llmPathPersistDebouncer.cancel();
    _textController.clear();
    await context.read<LlmConfigCubit>().setConfigPath(null);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = context.watch<LlmConfigCubit>().state;
    _syncFromState(state.configPathOverride);

    final resolved = state.effectiveConfigPath.trim();
    final llmFieldEmpty = _textController.text.trim().isEmpty;
    final llmEffectiveDisplay = resolved.isEmpty
        ? l10n.llm.configEffectivePathUnresolved
        : resolved;
    final llmHint = llmFieldEmpty
        ? '${l10n.cli.executablePathUsing}$llmEffectiveDisplay'
        : null;

    final isRemote = state.storageIsRemote;

    return TpPreferenceStack(
      title: l10n.llm.configPathLabel,
      subtitle: isRemote
          ? l10n.llm.configPathSessionCardDescriptionSsh
          : l10n.llm.configPathSessionCardDescription,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: TextField(
              key: AppKeys.llmConfigPathOverrideField,
              controller: _textController,
              focusNode: _llmPathFocus,
              enabled: !state.isLoading,
              decoration: InputDecoration(
                hintText: llmHint,
                hintMaxLines: 1,
                floatingLabelBehavior: FloatingLabelBehavior.never,
              ),
              onChanged: state.isLoading
                  ? null
                  : (_) => _scheduleDebouncedLlmPathPersist(),
              onSubmitted: state.isLoading
                  ? null
                  : (_) => _flushLlmConfigPathPersist(),
            ),
          ),
          if (!isRemote) ...[
            const SizedBox(width: 6),
            OutlinedButton.icon(
              key: AppKeys.llmConfigPathOverrideBrowseButton,
              onPressed: state.isLoading ? null : _pickFile,
              icon: Icon(
                Icons.folder_open_outlined,
                size: context.tpIconSizes.md,
              ),
              label: Text(l10n.cli.executablePathBrowse),
            ),
          ],
          const SizedBox(width: 6),
          TextButton(
            key: AppKeys.llmConfigPathOverrideResetButton,
            onPressed: state.isLoading || !state.isUsingCustomPath
                ? null
                : _reset,
            child: Text(l10n.cli.executablePathReset),
          ),
        ],
      ),
      showDividerBelow: true,
    );
  }
}
