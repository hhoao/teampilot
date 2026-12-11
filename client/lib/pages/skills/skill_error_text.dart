import 'package:flutter/widgets.dart';

import '../../cubits/skill_cubit.dart';
import '../../l10n/l10n_extensions.dart';

String skillErrorText(BuildContext context, String message) {
  final l10n = context.l10n.skills;
  return switch (message) {
    SkillCubit.registryAuthRequiredKey => l10n.registryAuthRequired,
    SkillCubit.installAlreadyExistsKey => l10n.installAlreadyExists,
    SkillCubit.installSourceUnavailableKey => l10n.installSourceUnavailable,
    SkillCubit.packageErrorDownloadFailedKey => l10n.packageErrorDownloadFailed,
    SkillCubit.packageErrorTooLargeKey => l10n.packageErrorTooLarge,
    SkillCubit.packageErrorInvalidArchiveKey => l10n.packageErrorInvalidArchive,
    SkillCubit.packageErrorHashMismatchKey => l10n.packageErrorHashMismatch,
    SkillCubit.packageErrorMissingSkillMdKey => l10n.packageErrorMissingSkillMd,
    SkillCubit.packageErrorResolveFailedKey => l10n.packageErrorResolveFailed,
    SkillCubit.packageErrorRegistryUnavailableKey =>
      l10n.packageErrorRegistryUnavailable,
    _ => message,
  };
}
