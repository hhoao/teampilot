import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/vault_cubit.dart';
import '../../l10n/app_localizations.dart';
import '../../models/vault_entry.dart';

String vaultTypeLabel(AppLocalizations l10n, VaultEntryType type) =>
    switch (type) {
      VaultEntryType.sshPassword => l10n.vault.typeSshPassword,
      VaultEntryType.sshPrivateKey => l10n.vault.typeSshPrivateKey,
      VaultEntryType.apiKey => l10n.vault.typeApiKey,
      VaultEntryType.login => l10n.vault.typeLogin,
      VaultEntryType.token => l10n.vault.typeToken,
      VaultEntryType.secureNote => l10n.vault.typeSecureNote,
      VaultEntryType.custom => l10n.vault.typeCustom,
    };

class VaultEntryList extends StatelessWidget {
  const VaultEntryList({required this.onOpen, super.key});

  final ValueChanged<VaultEntry> onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return BlocBuilder<VaultCubit, VaultState>(
      builder: (context, state) {
        if (state.entries.isEmpty) {
          return TpEmptyState(
            icon: Icons.lock_outline,
            title: l10n.vault.emptyTitle,
            hint: l10n.vault.emptyHint,
            centered: true,
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          itemCount: state.entries.length,
          itemBuilder: (context, index) {
            final entry = state.entries[index];
            return ListTile(
              key: Key('vault-entry-${entry.id}'),
              leading: Icon(entry.favorite ? Icons.star : Icons.key_outlined),
              title: Text(entry.title),
              subtitle: Text(
                '${vaultTypeLabel(l10n, entry.type)} · '
                '${entry.fields['username'] ?? entry.fields['provider'] ?? ''}',
              ),
              onTap: () => onOpen(entry),
            );
          },
        );
      },
    );
  }
}
