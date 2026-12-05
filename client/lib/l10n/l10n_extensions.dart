// Hand-maintained extensions for slang-generated [AppLocalizations].
// Edit shared lib/i18n/*.i18n.json or agent-package i18n JSON,
// then run `dart run tool/generate_l10n.dart` (see slang.yaml).

import '../models/managed_provider.dart';
import '../services/provider_usage/managed_provider_presets.dart';
import '../services/editor/editor_messages.dart';
import 'app_localizations.dart';

export 'app_localizations.dart';

extension AppLocalizationsX on AppLocalizations {
  /// Display name for a [LayoutPreferences.themeColorPreset] id.
  String themeColorPresetName(String id) {
    switch (id) {
      case 'ocean':
        return theme.presetOcean;
      case 'violet':
        return theme.presetViolet;
      case 'amber':
        return theme.presetAmber;
      case 'forest':
        return theme.presetForest;
      case 'graphite':
      default:
        return theme.presetGraphite;
    }
  }

  String providerListCaption(int modelCount, bool proxyEnabled) {
    final countPart = provider.listModelCount(count: modelCount);
    final proxyPart = proxyEnabled ? proxyOnShort : proxyOffShort;
    return '$countPart · $proxyPart';
  }

  /// Resolves a flat-map translation key, including parameterized messages.
  /// Unknown keys are returned verbatim.
  String translationText(
    String key, {
    Map<Symbol, Object?> namedArgs = const {},
    String? fallback,
  }) {
    final value = this[key];
    if (value is String) return value;
    if (value is Function) {
      return Function.apply(value, const [], namedArgs) as String;
    }
    return fallback ?? key;
  }

  /// Localized display label for an agent capability's stable `labelKey`.
  /// Unknown keys are returned verbatim.
  String appProviderToolLabel(String labelKey) => translationText(labelKey);

  String providerCredentialText(
    String key, {
    String? providerName,
    String? cliName,
    Map<Symbol, Object?> namedArgs = const {},
  }) {
    return translationText(
      key,
      namedArgs: {
        if (providerName != null) #name: providerName,
        if (cliName != null) #cliName: cliName,
        ...namedArgs,
      },
    );
  }

  String managedProviderPresetLabel(String id) {
    final preset = managedProviderPresetById(id);
    if (preset != null) {
      return translationText(preset.labelKey);
    }
    if (id == kManagedProviderQuickPresetCustomId) {
      return translationText('managedProviders.quickPresetCustom');
    }
    return id;
  }

  String managedProviderPresetHint(String id) {
    final preset = managedProviderPresetById(id);
    if (preset != null) {
      return translationText(preset.hintKey);
    }
    if (id == kManagedProviderQuickPresetCustomId) {
      return translationText('managedProviders.quickPresetCustomHint');
    }
    return '';
  }

  String managedProviderKindLabel(ManagedProviderKind kind) => switch (kind) {
    ManagedProviderKind.apiBalance => managedProviders.kindApiBalance,
    ManagedProviderKind.subscriptionQuota =>
      managedProviders.kindSubscriptionQuota,
    ManagedProviderKind.customHttp => managedProviders.kindCustomHttp,
    ManagedProviderKind.unknown => kind.value,
  };
}

// `BuildContextL10n` (context.l10n) lives in l10n_compat.dart and is exposed
// through the app_localizations.dart re-export below.

extension EditorL10n on AppLocalizations {
  String editorSnackbarMessage(String code) {
    final diff = diffEditorSnackbarMessage(code);
    if (diff != null) return diff;
    if (code.startsWith(EditorMessage.saveFailedPrefix)) {
      final detail = code.substring(EditorMessage.saveFailedPrefix.length);
      return editor.saveFailed(error: detail);
    }
    return switch (code) {
      EditorMessage.binaryFile => editor.binaryFileHint,
      EditorMessage.readOnly => editor.fileReadOnly,
      EditorMessage.fileNotFound => editor.fileNotFound,
      EditorMessage.fileTooLarge => editor.fileTooLarge,
      EditorMessage.imageTooLarge => editor.imageTooLarge,
      EditorMessage.imageDecodeFailed => editor.imageDecodeFailed,
      EditorMessage.couldNotRead => editor.couldNotReadFile,
      _ => code,
    };
  }

  String editorPanelErrorMessage(String code) => editorSnackbarMessage(code);

  /// Localized text for diff-editor snackbar codes, or null when unrelated.
  String? diffEditorSnackbarMessage(String code) {
    if (code == 'diff.reloadAfterSaveFailed') {
      return diff.reloadAfterSaveFailed;
    }
    if (code == 'diff.fileReloadedAfterDiffWrite') {
      return diff.fileReloadedAfterDiffWrite;
    }
    const applyPrefix = 'diff.applyFailed: ';
    if (code.startsWith(applyPrefix)) {
      return diff.applyFailed(error: code.substring(applyPrefix.length));
    }
    const savePrefix = 'diff.saveFailed: ';
    if (code.startsWith(savePrefix)) {
      return diff.saveFailed(error: code.substring(savePrefix.length));
    }
    return null;
  }
}

bool isDiffEditorSurfaceSnackbar(String code) =>
    const {
      'diff.reloadAfterSaveFailed',
      'diff.fileReloadedAfterDiffWrite',
    }.contains(code) ||
    code.startsWith('diff.applyFailed: ') ||
    code.startsWith('diff.saveFailed: ');
