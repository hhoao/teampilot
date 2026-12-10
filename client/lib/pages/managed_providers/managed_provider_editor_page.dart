import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/app_provider_cubit.dart';
import '../../cubits/managed_provider_cubit.dart';
import '../../cubits/managed_provider_usage_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../services/provider_usage/managed_provider_catalog.dart';
import '../../services/provider_usage/managed_provider_cli_binding.dart';
import '../../services/provider_usage/managed_provider_secret_store.dart';
import '../../services/provider_usage/managed_provider_vault_writer.dart';
import '../../services/vault/credential_capture.dart';
import '../../services/vault/vault_service.dart';
import '../../services/vault/vault_unlock_gate.dart';
import '../vault/vault_secret_reveal.dart';
import '../../widgets/app_toast/app_toast.dart';
import '../../utils/managed_provider_error_localization.dart';
import 'managed_provider_editor_field_examples.dart';
import 'managed_provider_editor_section_shell.dart';
import 'managed_provider_editor_sections.dart';
import 'managed_provider_editor_validation.dart';
import 'managed_provider_official_credentials.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

class ManagedProviderEditorPage extends StatefulWidget {
  const ManagedProviderEditorPage({
    this.provider,
    this.embedded = false,
    this.onBack,
    super.key,
  });

  final ManagedProvider? provider;
  final bool embedded;
  final VoidCallback? onBack;

  @override
  State<ManagedProviderEditorPage> createState() =>
      _ManagedProviderEditorPageState();
}

class _ManagedProviderEditorPageState extends State<ManagedProviderEditorPage> {
  ManagedProviderCatalog? _catalogCache;

  /// Built on first use so the inherited catalog can be read from a build
  /// (or a post-mount callback), never from [initState].
  ManagedProviderCatalog get _catalog =>
      _catalogCache ??= ManagedProviderCatalog(
        registry: AgentCatalogScope.of(context),
      );
  late final TextEditingController _name;
  late final TextEditingController _queryId;
  late final TextEditingController _endpoint;
  late final TextEditingController _responsePath;
  late final TextEditingController _requestMapping;
  late final TextEditingController _currency;
  late final TextEditingController _unit;
  late final TextEditingController _decimalPlaces;
  late final TextEditingController _credentialSecret;
  late final FocusNode _credentialSecretFocus;
  late final TextEditingController _credentialName;
  late final TextEditingController _credentialField;
  late final TextEditingController _credentialPlacement;
  late final TextEditingController _credentialTemplate;
  late final TextEditingController _headers;
  late final TextEditingController _windows;
  late ManagedProviderKind _kind;
  late String _method;
  late bool _enabled;
  late bool _showPercent;
  late ManagedProviderEditorSchema _schema;
  String? _credentialPrefix;
  ManagedProviderPreset? _selectedPreset;

  /// Where this entry's query credential comes from. Owned as a typed value;
  /// the CLI-login and linked-provider variants name their target directly.
  late ManagedProviderCredentialSource _source;

  final _editorFormKey = GlobalKey<TpFormState>();
  String? _formError;
  bool _saving = false;

  ManagedProvider? _savedProvider;

  ManagedProvider? get _provider => _savedProvider ?? widget.provider;

  /// Stable id for the entry across the editor session: new entries get it
  /// at editor open so the per-entry CLI credential row can bind (and be
  /// logged into) even before the first save.
  late final String _entryId =
      _provider?.id ?? 'managed-${DateTime.now().millisecondsSinceEpoch}';

  /// Secret-store reference for this entry's own secret.
  String get _secretRef => 'managed-provider:$_entryId';

  @override
  void initState() {
    super.initState();
    final provider = _provider;
    final endpoint = provider?.endpointConfig;
    final display = provider?.displayConfig;
    _name = TextEditingController(text: provider?.name ?? '');
    _queryId = TextEditingController(
      text: provider?.queryId ?? httpJsonMappingQueryId,
    );
    _endpoint = TextEditingController(text: endpoint?.url ?? '');
    _responsePath = TextEditingController(text: endpoint?.responsePath ?? '');
    _requestMapping = TextEditingController(
      text: _prettyJson(endpoint?.body ?? const <String, Object?>{}),
    );
    _currency = TextEditingController(text: display?.currency ?? '');
    _unit = TextEditingController(text: display?.unit ?? '');
    _decimalPlaces = TextEditingController(
      text: display?.decimalPlaces?.toString() ?? '',
    );
    _credentialSecret = TextEditingController();
    _credentialSecretFocus = FocusNode();
    _credentialName = TextEditingController(
      text: endpoint?.credentialName ?? '',
    );
    _credentialField = TextEditingController(
      text: endpoint?.credentialField ?? '',
    );
    _credentialPlacement = TextEditingController(
      text: endpoint?.credentialPlacement ?? 'header',
    );
    _credentialTemplate = TextEditingController(
      text: endpoint?.credentialTemplate ?? '',
    );
    _headers = TextEditingController(
      text: _prettyJson(
        endpoint?.headers.map((key, value) => MapEntry(key, value)) ??
            const <String, Object?>{},
      ),
    );
    _windows = TextEditingController(
      text: endpoint == null || endpoint.windows.isEmpty
          ? ''
          : const JsonEncoder.withIndent('  ').convert(
              endpoint.windows.map((window) => window.toJson()).toList(),
            ),
    );
    _credentialPrefix = endpoint?.credentialPrefix;
    _kind = provider?.kind == ManagedProviderKind.unknown
        ? ManagedProviderKind.customHttp
        : provider?.kind ?? ManagedProviderKind.customHttp;
    _method = endpoint?.method.toUpperCase() ?? 'GET';
    _enabled = provider?.enabled ?? true;
    _showPercent = display?.showPercent ?? false;
    _source = provider?.credentialSource ??
        ManagedProviderOwnSecret(secretRef: _secretRef);
    _schema = _derivedSchema();
  }

  @override
  void dispose() {
    for (final controller in [
      _name,
      _queryId,
      _endpoint,
      _responsePath,
      _requestMapping,
      _currency,
      _unit,
      _decimalPlaces,
      _credentialSecret,
      _credentialName,
      _credentialField,
      _credentialPlacement,
      _credentialTemplate,
      _headers,
      _windows,
    ]) {
      controller.dispose();
    }
    _credentialSecretFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = _provider;
    final l10n = context.l10n;
    final cliLogin = _source is ManagedProviderCliLogin;
    final form = SafeArea(
      child: TpForm(
        key: _editorFormKey,

        // Non-lazy scrolling keeps every section's TpFormFields mounted:
        // click-time validation must see collapsed and off-screen sections
        // alike, and lazy recycling would unregister their fields.
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: widget.embedded
              ? const EdgeInsets.fromLTRB(0, 8, 0, 80)
              : const EdgeInsets.fromLTRB(20, 8, 20, 80),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_formError != null) _ErrorBanner(message: _formError!),
              ManagedProviderEditorSectionShell(
                key: const Key('managed-provider-section-basics'),
                title: l10n.managedProviders.basicsSectionTitle,
                initiallyExpanded: true,
                child: ManagedProviderBasicsSection(
                  catalog: _catalog,
                  schema: _schema,
                  showPresetSelector: provider == null,
                  selectedPreset: _selectedPreset,
                  nameController: _name,
                  credentialSecretController: _credentialSecret,
                  credentialSecretFocusNode: _credentialSecretFocus,
                  credentialConfigured: _credentialConfigured,
                  enabled: _enabled,
                  hideSecret: _source is! ManagedProviderOwnSecret,
                  onQuickPresetChanged: _handleQuickPresetChanged,
                  onEnabledChanged: _setEnabled,
                  onRevealSecret: () => revealVaultSecret(
                    context,
                    _vaultEntryId,
                    _credentialField.text.trim().isEmpty
                        ? 'apiKey'
                        : _credentialField.text.trim(),
                  ),
                ),
              ),
              if (_schema.hasSection(ManagedProviderEditorSection.query)) ...[
                const SizedBox(height: 12),
                ManagedProviderEditorSectionShell(
                  key: const Key('managed-provider-section-query'),
                  title: l10n.managedProviders.querySectionTitle,
                  referenceTip: managedProviderHttpJsonReferenceTip(l10n),
                  initiallyExpanded: _queryInitiallyExpanded,
                  child: ManagedProviderQuerySection(
                    schema: _schema,
                    endpointController: _endpoint,
                    method: _method,
                    responsePathController: _responsePath,
                    requestMappingController: _requestMapping,
                    headersController: _headers,
                    windowsController: _windows,
                    onMethodChanged: (value) => setState(() => _method = value),
                    strictEndpointResolver: () =>
                        _queryId.text.trim() == httpJsonMappingQueryId ||
                        _kind == ManagedProviderKind.customHttp,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              ManagedProviderEditorSectionShell(
                key: const Key('managed-provider-section-credentials'),
                title: l10n.managedProviders.credentialsSectionTitle,
                referenceTip: cliLogin
                    ? null
                    : managedProviderHttpJsonReferenceTip(l10n),
                initiallyExpanded: _credentialsInitiallyExpanded,
                child: cliLogin
                    ? ManagedProviderOfficialCredentials(
                        cli: (_source as ManagedProviderCliLogin).cli,
                        rowId: (_source as ManagedProviderCliLogin).rowId,
                        managedProviderId: _entryId,
                        managedProviderName: _name.text.trim(),
                      )
                    : ManagedProviderCredentialsSection(
                        schema: _schema,
                        credentialNameController: _credentialName,
                        credentialFieldController: _credentialField,
                        credentialPlacementController: _credentialPlacement,
                        credentialTemplateController: _credentialTemplate,
                        credentialConfigured: _credentialConfigured,
                        onCredentialFieldChanged: _handleCredentialFieldChanged,
                        credentialLinkModeSelector:
                            _buildCredentialLinkModeSelector(context),
                        linkedProviderSummary: _buildLinkedProviderSummary(
                          context,
                        ),
                      ),
              ),
              const SizedBox(height: 12),
              ManagedProviderEditorSectionShell(
                key: const Key('managed-provider-section-display'),
                title: l10n.managedProviders.displaySectionTitle,
                initiallyExpanded: _displayInitiallyExpanded,
                badge: _displayInitiallyExpanded
                    ? l10n.managedProviders.sectionConfiguredBadge
                    : null,
                child: ManagedProviderDisplaySection(
                  schema: _schema,
                  currencyController: _currency,
                  unitController: _unit,
                  decimalPlacesController: _decimalPlaces,
                  showPercent: _showPercent,
                  onShowPercentChanged: (value) =>
                      setState(() => _showPercent = value),
                ),
              ),
              const SizedBox(height: 12),
              if (_schema.hasEditableAdvancedFields)
                ManagedProviderEditorSectionShell(
                  key: const Key('managed-provider-section-advanced'),
                  title: l10n.managedProviders.advancedSectionTitle,
                  initiallyExpanded: _advancedInitiallyExpanded,
                  badge: _advancedInitiallyExpanded
                      ? l10n.managedProviders.sectionConfiguredBadge
                      : null,
                  child: ManagedProviderAdvancedSection(
                    schema: _schema,
                    kind: _kind,
                    queryController: _queryId,
                    onKindChanged: _setKind,
                  ),
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TpButton(
                      key: const Key('managed-provider-save'),
                      onPressed: _saving ? null : _save,
                      child: Text(
                        _saving
                            ? l10n.managedProviders.saving
                            : l10n.managedProviders.saveProvider,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TpButton(
                      key: const Key('managed-provider-test-query'),
                      variant: TpButtonVariant.outline,
                      onPressed: _saving ? null : _testQuery,
                      child: Text(l10n.managedProviders.testProviderQuery),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (widget.embedded) {
      return Column(
        children: [
          _EmbeddedEditorHeader(
            title: provider == null
                ? l10n.managedProviders.newTitle
                : l10n.managedProviders.editTitle,
            showDelete: provider != null,
            deleteEnabled: !_saving,
            onBack: _handleBack,
            onDelete: _delete,
          ),
          Expanded(child: form),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(
          provider == null
              ? l10n.managedProviders.newTitle
              : l10n.managedProviders.editTitle,
        ),
        actions: [
          if (provider != null)
            IconButton(
              key: const Key('managed-provider-delete'),
              tooltip: l10n.managedProviders.delete,
              onPressed: _saving ? null : _delete,
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      body: form,
    );
  }

  void _handleQuickPresetChanged(String id) {
    if (id == kManagedProviderQuickPresetCustomId) {
      _resetToCustomTemplate();
      return;
    }
    final preset = _catalog.presetById(id);
    if (preset != null) {
      _applyPreset(preset);
    }
  }

  void _resetToCustomTemplate() {
    setState(() {
      _selectedPreset = null;
      _name.clear();
      _queryId.text = httpJsonMappingQueryId;
      _endpoint.clear();
      _responsePath.clear();
      _requestMapping.text = _prettyJson(const <String, Object?>{});
      _kind = ManagedProviderKind.customHttp;
      _method = 'GET';
      _credentialSecret.clear();
      _credentialName.clear();
      _credentialField.clear();
      _credentialPlacement.text = 'header';
      _credentialTemplate.clear();
      _headers.text = _prettyJson(const <String, Object?>{});
      _windows.clear();
      _credentialPrefix = null;
      _currency.clear();
      _unit.clear();
      _decimalPlaces.clear();
      _enabled = true;
      _showPercent = false;
      _source = ManagedProviderOwnSecret(secretRef: _secretRef);
      _schema = _derivedSchema();
      _formError = null;
    });
  }

  void _applyPreset(ManagedProviderPreset preset) {
    final template = preset.template;
    final endpoint = template.endpointConfig;
    final display = template.displayConfig;
    setState(() {
      _selectedPreset = preset;
      _name.text = template.name;
      _queryId.text = template.queryId;
      _endpoint.text = endpoint.url;
      _responsePath.text = endpoint.responsePath ?? '';
      _requestMapping.text = _prettyJson(endpoint.body);
      _kind = template.kind;
      _method = endpoint.method.toUpperCase();
      _credentialName.text = endpoint.credentialName ?? '';
      _credentialField.text = endpoint.credentialField ?? '';
      _credentialPlacement.text = endpoint.credentialPlacement;
      _credentialTemplate.text = endpoint.credentialTemplate ?? '';
      _headers.text = _prettyJson(
        endpoint.headers.map((key, value) => MapEntry(key, value)),
      );
      _windows.text = endpoint.windows.isEmpty
          ? ''
          : const JsonEncoder.withIndent('  ').convert(
              endpoint.windows.map((window) => window.toJson()).toList(),
            );
      _credentialPrefix = endpoint.credentialPrefix;
      _currency.text = display.currency ?? '';
      _unit.text = display.unit ?? '';
      _decimalPlaces.text = display.decimalPlaces?.toString() ?? '';
      _enabled = template.enabled;
      _showPercent = display.showPercent;
      _source = _bindPresetSource(template.credentialSource);
      _schema = _derivedSchema();
      if (!_schemaRequiresSecret(_schema)) _credentialSecret.clear();
      _formError = null;
    });
  }

  /// Expands a preset's intent into this entry's concrete source: a CLI login
  /// names the entry's dedicated row; a linked provider starts unbound.
  ManagedProviderCredentialSource _bindPresetSource(
    ManagedProviderCredentialSource source,
  ) {
    switch (source) {
      case ManagedProviderCliLogin(:final cli):
        return ManagedProviderCliLogin(
          cli: cli,
          rowId: managedProviderCliRowId(cli, _entryId),
        );
      case ManagedProviderLinkedProvider(:final cli):
        return ManagedProviderLinkedProvider(cli: cli, providerId: '');
      case ManagedProviderOwnSecret():
        return ManagedProviderOwnSecret(secretRef: _secretRef);
    }
  }

  void _handleBack() {
    final onBack = widget.onBack;
    if (onBack != null) {
      onBack();
      return;
    }
    Navigator.of(context).pop();
  }

  void _setKind(ManagedProviderKind value) {
    setState(() {
      _kind = value;
      _schema = _derivedSchema();
    });
  }

  void _handleCredentialFieldChanged(String _) {
    final next = _derivedSchema();
    if (next == _schema) return;
    setState(() {
      _schema = next;
      if (!_schemaRequiresSecret(next)) _credentialSecret.clear();
    });
  }

  ManagedProviderEditorSchema _derivedSchema() =>
      ManagedProviderEditorSchema.fromProvider(_draftProvider()).withFirstQuery(
        _selectedPreset?.firstQuery ?? false,
      );

  ManagedProvider _draftProvider() {
    return ManagedProvider(
      id: _provider?.id ?? '',
      name: _name.text.trim(),
      kind: _kind,
      queryId: _queryId.text.trim().isEmpty
          ? httpJsonMappingQueryId
          : _queryId.text.trim(),
      credentialSource: _source,
      endpointConfig: ManagedProviderEndpointConfig(
        url: _endpoint.text.trim(),
        method: _method,
        responsePath: _responsePath.text.trim().isEmpty
            ? null
            : _responsePath.text.trim(),
        body: decodeJsonObject(_requestMapping.text) ?? const {},
        headers: _decodeHeaders(_headers.text),
        windows: _decodeWindows(_windows.text),
        credentialTemplate: _credentialTemplate.text.trim().isEmpty
            ? null
            : _credentialTemplate.text.trim(),
        credentialName: _credentialName.text.trim().isEmpty
            ? null
            : _credentialName.text.trim(),
        credentialField: _credentialField.text.trim().isEmpty
            ? null
            : _credentialField.text.trim(),
        credentialPlacement: _credentialPlacement.text.trim().isEmpty
            ? 'header'
            : _credentialPlacement.text.trim().toLowerCase(),
        credentialPrefix: _credentialPrefix,
      ),
      displayConfig: ManagedProviderDisplayConfig(
        currency: _currency.text.trim().isEmpty ? null : _currency.text.trim(),
        unit: _unit.text.trim().isEmpty ? null : _unit.text.trim(),
        decimalPlaces: int.tryParse(_decimalPlaces.text.trim()),
        showPercent: _showPercent,
      ),
      enabled: _enabled,
    );
  }

  bool get _queryInitiallyExpanded =>
      _kind == ManagedProviderKind.customHttp ||
      _source is ManagedProviderCliLogin ||
      (_schema.firstQuery && _selectedPreset == null);

  /// True when the credential-source mode picker can be offered (own secret
  /// or linked provider; a preset-fixed CLI login has no picker).
  bool get _canPickCredentialLinkMode =>
      _source is! ManagedProviderCliLogin;

  Widget? _buildCredentialLinkModeSelector(BuildContext context) {
    if (!_canPickCredentialLinkMode) return null;
    final l10n = context.l10n;
    final appCubit = context.read<AppProviderCubit>();
    final options = <(String, String)>[
      ('', l10n.managedProviders.credentialLinkManual),
    ];
    for (final cli in AgentCatalogScope.of(
      context,
    ).all.map((definition) => definition.id)) {
      for (final row in appCubit.state.providersFor(cli)) {
        if (!row.requiresApiKey) continue;
        if (row.credentialLink.trim() == _entryId) continue;
        options.add((
          '${cli.value}\u0000${row.id}',
          '${row.name} (${cli.value})',
        ));
      }
    }
    final linked = _source;
    final currentValue = linked is ManagedProviderLinkedProvider
        ? '${linked.cli.value}\u0000${linked.providerId}'
        : '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.managedProviders.credentialLinkMode,
          style: TpTextStyles.of(context).smSemibold,
        ),
        const SizedBox(height: 6),
        TpSelect<String>(
          key: const Key('managed-provider-credential-link'),
          items: [for (final option in options) option.$1],
          initialItem: currentValue,
          itemLabel: (value) {
            for (final option in options) {
              if (option.$1 == value) return option.$2;
            }
            return value;
          },
          onChanged: (value) {
            if (value != null) _handleCredentialLinkModeChanged(value);
          },
          decoration: TpSelectDecorations.themed(context),
          overlayHeight: kTpSelectDefaultOverlayHeight,
        ),
      ],
    );
  }

  /// Names the provider row a linked entry reads its credential from.
  Widget? _buildLinkedProviderSummary(BuildContext context) {
    final source = _source;
    if (source is! ManagedProviderLinkedProvider) return null;
    final rows = context.read<AppProviderCubit>().state.providersFor(
      source.cli,
    );
    var name = '';
    for (final row in rows) {
      if (row.id == source.providerId) {
        name = row.name;
        break;
      }
    }
    return ManagedProviderLinkedCredentials(providerName: name);
  }

  void _handleCredentialLinkModeChanged(String value) {
    setState(() {
      if (value.isEmpty) {
        _source = ManagedProviderOwnSecret(
          secretRef: _secretRef,
          vaultEntryId: _vaultEntryId,
        );
        return;
      }
      final parts = value.split('\u0000');
      final cli = tryDecodeAgentId(parts.first);
      if (cli == null || parts.length < 2) return;
      _credentialSecret.clear();
      // Linked rows read the provider row's key under its credentialField.
      if (_credentialField.text.trim().isEmpty) {
        _credentialField.text = 'apiKey';
      }
      _source = ManagedProviderLinkedProvider(cli: cli, providerId: parts[1]);
    });
  }

  bool get _credentialConfigured {
    final source = _source;
    return switch (source) {
      ManagedProviderOwnSecret(:final vaultEntryId, :final secretRef) =>
        (vaultEntryId ?? '').trim().isNotEmpty || secretRef.trim().isNotEmpty,
      ManagedProviderCliLogin(:final rowId) => rowId.trim().isNotEmpty,
      ManagedProviderLinkedProvider(:final providerId) =>
        providerId.trim().isNotEmpty,
    };
  }

  bool get _credentialsInitiallyExpanded {
    if (_source is! ManagedProviderOwnSecret) return true;
    final provider = _provider;
    if (provider == null) return false;
    final endpoint = provider.endpointConfig;
    return endpoint.credentialName != null &&
            endpoint.credentialName!.isNotEmpty ||
        endpoint.credentialField != null &&
            endpoint.credentialField!.isNotEmpty ||
        endpoint.credentialPlacement != 'header' ||
        endpoint.credentialPrefix != null &&
            endpoint.credentialPrefix!.isNotEmpty;
  }

  bool get _displayInitiallyExpanded {
    final provider = _provider;
    if (provider == null) return false;
    final display = provider.displayConfig;
    return display.currency != null && display.currency!.isNotEmpty ||
        display.unit != null && display.unit!.isNotEmpty ||
        display.decimalPlaces != null ||
        display.showPercent;
  }

  bool get _advancedInitiallyExpanded {
    if (!_schema.hasEditableAdvancedFields) return false;
    final provider = _provider;
    if (provider == null) return false;
    return provider.queryId != httpJsonMappingQueryId ||
        provider.kind != ManagedProviderKind.customHttp;
  }

  String? get _vaultEntryId {
    final source = _source;
    return source is ManagedProviderOwnSecret ? source.vaultEntryId : null;
  }

  bool _schemaRequiresSecret(ManagedProviderEditorSchema schema) =>
      schema.fields.any(
        (field) =>
            field.kind == ManagedProviderEditorFieldKind.secret &&
            field.required,
      );

  Future<void> _save() async {
    if (!(_editorFormKey.currentState?.validate() ?? false)) return;
    final name = _name.text.trim();
    final queryId = _queryId.text.trim();
    final endpoint = _endpoint.text.trim();
    final body = decodeJsonObject(_requestMapping.text) ?? const {};
    final decimalPlaces = int.tryParse(_decimalPlaces.text.trim());
    final windows = _decodeWindows(_windows.text);

    setState(() {
      _saving = true;
      _formError = null;
    });
    final cubit = context.read<ManagedProviderCubit>();
    final secretStore = context.read<ManagedProviderSecretStore>();
    final now = DateTime.now().millisecondsSinceEpoch;
    final current = _provider;
    final shouldRunFirstQuery = current == null && _schema.firstQuery;
    final providerId = _entryId;
    final credentialField = _credentialField.text.trim();
    final credentialSecret = _credentialSecret.text.trim();
    final ownsSecret = _source is ManagedProviderOwnSecret;
    var credentialValues = const <String, String>{};
    var requiredSecretsToKeep = _requiredSecretFields(_schema);
    if (!ownsSecret) {
      // The credential comes from a CLI login or a linked provider row — no
      // stored secret and no required-secret validation for this entry.
      requiredSecretsToKeep = const {};
      if (_source case ManagedProviderLinkedProvider(:final providerId)
          when providerId.trim().isEmpty) {
        setState(() {
          _saving = false;
          _formError = context.l10n.managedProviders.credentialLinkEmpty;
        });
        return;
      }
    } else if (credentialSecret.isNotEmpty) {
      if (credentialField.isEmpty) {
        setState(() {
          _saving = false;
          _formError = context.l10n.managedProviders.credentialFieldRequired;
        });
        return;
      }
      credentialValues = {credentialField: credentialSecret};
      requiredSecretsToKeep = requiredSecretsToKeep
          .where((field) => field != credentialField)
          .toSet();
    }
    if (requiredSecretsToKeep.isNotEmpty) {
      final hasExisting = (_vaultEntryId ?? '').trim().isNotEmpty
          ? await _vaultHasRequiredSecrets(
              context.read<VaultService>(),
              _vaultEntryId!,
              requiredSecretsToKeep,
            )
          : await _existingCredentialHasRequiredSecrets(
              store: secretStore,
              secretRef: ownsSecret ? _secretRef : '',
              fields: requiredSecretsToKeep,
            );
      if (!mounted) return;
      if (!hasExisting) {
        setState(() {
          _saving = false;
          _formError = context.l10n.managedProviders.missingCredential;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _credentialSecretFocus.requestFocus();
          final focusContext = _credentialSecretFocus.context;
          if (focusContext != null && focusContext.mounted) {
            Scrollable.ensureVisible(
              focusContext,
              alignment: 0.1,
              duration: const Duration(milliseconds: 200),
            );
          }
        });
        return;
      }
    }
    final next = ManagedProvider(
      id: providerId,
      name: name,
      kind: _kind,
      queryId: queryId,
      brand: current?.brand,
      websiteUrl: current?.websiteUrl ?? '',
      credentialSource: ownsSecret
          ? ManagedProviderOwnSecret(
              secretRef: _secretRef,
              vaultEntryId: _vaultEntryId,
            )
          : _source,
      endpointConfig: ManagedProviderEndpointConfig(
        url: endpoint,
        method: _method,
        responsePath: _responsePath.text.trim().isEmpty
            ? null
            : _responsePath.text.trim(),
        body: body,
        headers: _decodeHeaders(_headers.text),
        windows: windows,
        unknownFields: current?.endpointConfig.unknownFields ?? const {},
        credentialTemplate: _credentialTemplate.text.trim().isEmpty
            ? null
            : _credentialTemplate.text.trim(),
        credentialName: _credentialName.text.trim().isEmpty
            ? null
            : _credentialName.text.trim(),
        credentialField: _credentialField.text.trim().isEmpty
            ? null
            : _credentialField.text.trim(),
        credentialPlacement: _credentialPlacement.text.trim().isEmpty
            ? 'header'
            : _credentialPlacement.text.trim().toLowerCase(),
        credentialPrefix: _credentialPrefix,
      ),
      displayConfig: ManagedProviderDisplayConfig(
        currency: _currency.text.trim().isEmpty ? null : _currency.text.trim(),
        unit: _unit.text.trim().isEmpty ? null : _unit.text.trim(),
        decimalPlaces: decimalPlaces,
        showPercent: _showPercent,
        unknownFields: current?.displayConfig.unknownFields ?? const {},
      ),
      unknownFields: current?.unknownFields ?? const {},
      enabled: _enabled,
      createdAt: current == null || current.createdAt == 0
          ? now
          : current.createdAt,
      updatedAt: now,
    );
    // Vault-backed rows need no pre-read: capture merges the owner entry.
    // Reading it here would throw while the encrypted vault is locked, before
    // the writer can prompt for unlock.
    final existingValues = current == null
        ? const <String, String>{}
        : (_vaultEntryId ?? '').trim().isNotEmpty
        ? const <String, String>{}
        : await _legacyManagedFields(secretStore, ownsSecret ? _secretRef : '');
    if (!mounted) return;
    var persisted = next;
    try {
      if (credentialValues.isNotEmpty) {
        persisted = await saveManagedProviderWithVault(
          provider: next,
          existingValues: existingValues,
          secretValues: credentialValues,
          capture: context.read<VaultCredentialCapture>(),
          unlockGate: context.read<VaultUnlockGate>(),
          persist: (value) async {
            await cubit.upsert(value);
            if (cubit.state.errorCode != null) {
              throw const _ManagedProviderEditorPersistenceFailed();
            }
          },
        );
        if (mounted) setState(() => _savedProvider = persisted);
      } else {
        await cubit.upsert(next);
        if (cubit.state.errorCode != null) {
          throw const _ManagedProviderEditorPersistenceFailed();
        }
      }
    } on VaultSaveBlockedException {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _formError = context.l10n.vault.lockedSaveBlocked;
      });
      return;
    } on _ManagedProviderEditorPersistenceFailed {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _formError = managedProviderErrorMessage(
          context.l10n,
          providerCode: cubit.state.errorCode,
          detail: cubit.state.errorMessage,
        );
      });
      return;
    } on Object {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _formError = context.l10n.managedProviders.credentialSaveFailed;
      });
      return;
    }
    if (!mounted) return;
    if (shouldRunFirstQuery) {
      final vaultBacked = _vaultEntryIdOf(persisted) != null;
      final usageCubit = context.read<ManagedProviderUsageCubit>();
      if (!vaultBacked ||
          await context.read<VaultUnlockGate>().ensureUnlocked()) {
        await usageCubit.queryProvider(persisted);
      } else if (mounted) {
        setState(() => _formError = context.l10n.vault.lockedQueryBlocked);
      }
      if (!mounted) return;
    }
    setState(() => _saving = false);
    if (cubit.state.errorCode != null) {
      setState(
        () => _formError = managedProviderErrorMessage(
          context.l10n,
          providerCode: cubit.state.errorCode,
          detail: cubit.state.errorMessage,
        ),
      );
      return;
    }
    AppToast.show(
      context,
      message: context.l10n.managedProviders.saved,
      variant: TpToastVariant.success,
    );
    _handleBack();
  }

  Future<void> _delete() async {
    final provider = _provider;
    if (provider == null) return;
    setState(() => _saving = true);
    await context.read<ManagedProviderCubit>().delete(provider.id);
    if (!mounted) return;
    setState(() => _saving = false);
    if (context.read<ManagedProviderCubit>().state.errorCode != null) {
      setState(
        () => _formError = managedProviderErrorMessage(
          context.l10n,
          providerCode: context.read<ManagedProviderCubit>().state.errorCode,
          detail: context.read<ManagedProviderCubit>().state.errorMessage,
        ),
      );
      return;
    }
    _handleBack();
  }

  Future<void> _testQuery() async {
    final draft = _draftProviderForQuery();
    if (draft == null) return;
    final credentialOverride = _credentialOverrideForQuery();
    final l10n = context.l10n;
    var blocked = false;
    if (credentialOverride == null &&
        (_vaultEntryId ?? '').trim().isNotEmpty) {
      blocked = !await context.read<VaultUnlockGate>().ensureUnlocked();
    }
    if (!mounted) return;
    if (blocked) {
      AppToast.show(
        context,
        message: l10n.vault.lockedQueryBlocked,
        variant: TpToastVariant.error,
      );
      return;
    }
    setState(() => _saving = true);
    final snapshot = await context
        .read<ManagedProviderUsageCubit>()
        .queryProvider(draft, credentialOverride: credentialOverride);
    if (!mounted) return;
    setState(() => _saving = false);
    final failed =
        snapshot?.status == ProviderUsageStatus.error ||
        snapshot?.status == ProviderUsageStatus.unsupported;
    AppToast.show(
      context,
      message: failed
          ? snapshot?.status == ProviderUsageStatus.unsupported
                ? context.l10n.managedProviders.queryUnsupported
                : snapshot == null
                ? context.l10n.managedProviders.queryFailed
                : managedProviderSnapshotErrorMessage(context.l10n, snapshot)
          : context.l10n.managedProviders.queryCompleted,
      variant: failed ? TpToastVariant.error : TpToastVariant.success,
    );
  }

  ManagedProvider? _draftProviderForQuery() {
    final name = _name.text.trim();
    final queryId = _queryId.text.trim();
    final endpoint = _endpoint.text.trim();
    final body = decodeJsonObject(_requestMapping.text);
    if (name.isEmpty || queryId.isEmpty) {
      setState(
        () => _formError = context.l10n.managedProviders.nameAdapterError,
      );
      return null;
    }
    if (body == null || mappingContainsCredentialKey(body)) {
      setState(
        () => _formError = context.l10n.managedProviders.secretMappingError,
      );
      return null;
    }
    final windows = _decodeWindows(_windows.text);
    final current = _provider;
    if ((queryId == httpJsonMappingQueryId ||
            _kind == ManagedProviderKind.customHttp) &&
        !isAllowedManagedProviderEndpoint(endpoint, allowHttpLocalhost: true)) {
      setState(() => _formError = context.l10n.managedProviders.endpointError);
      return null;
    }
    return ManagedProvider(
      id: _entryId,
      name: name,
      kind: _kind,
      queryId: queryId,
      credentialSource: _source is ManagedProviderOwnSecret
          ? ManagedProviderOwnSecret(
              secretRef: _secretRef,
              vaultEntryId: _vaultEntryId,
            )
          : _source,
      endpointConfig: ManagedProviderEndpointConfig(
        url: endpoint,
        method: _method,
        responsePath: _responsePath.text.trim().isEmpty
            ? null
            : _responsePath.text.trim(),
        body: body,
        headers: _decodeHeaders(_headers.text),
        windows: windows,
        credentialTemplate: _credentialTemplate.text.trim().isEmpty
            ? null
            : _credentialTemplate.text.trim(),
        credentialName: _credentialName.text.trim().isEmpty
            ? null
            : _credentialName.text.trim(),
        credentialField: _credentialField.text.trim().isEmpty
            ? null
            : _credentialField.text.trim(),
        credentialPlacement: _credentialPlacement.text.trim().isEmpty
            ? 'header'
            : _credentialPlacement.text.trim().toLowerCase(),
        credentialPrefix: _credentialPrefix,
      ),
      displayConfig: current?.displayConfig,
      enabled: _enabled,
    );
  }

  /// The secret currently typed into the form, handed to a one-shot test query
  /// without persisting it. Linked providers and CLI logins resolve live, so
  /// they never supply an override.
  ProviderCredentialScope? _credentialOverrideForQuery() {
    if (_source is! ManagedProviderOwnSecret) return null;
    final field = _credentialField.text.trim();
    final secret = _credentialSecret.text.trim();
    if (field.isEmpty || secret.isEmpty) return null;
    return ManagedProviderCredentialScope({field: secret});
  }

  Future<void> _setEnabled(bool value) async {
    setState(() => _enabled = value);
    final id = _provider?.id;
    if (id == null) return;
    final cubit = context.read<ManagedProviderCubit>();
    if (value) {
      await cubit.enable(id);
    } else {
      await cubit.disable(id);
    }
  }

  static String _prettyJson(Map<String, Object?> value) {
    if (value.isEmpty) return '{}';
    return const JsonEncoder.withIndent('  ').convert(value);
  }

  static Map<String, String> _decodeHeaders(String raw) {
    final parsed = decodeJsonObject(raw);
    if (parsed == null) return const {};
    return {
      for (final entry in parsed.entries)
        if (entry.value is String) entry.key: entry.value as String,
    };
  }

  static List<ManagedProviderUsageWindow> _decodeWindows(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const [];
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is Map<String, Object?>)
            ManagedProviderUsageWindow.fromJson(item)
          else if (item is Map)
            ManagedProviderUsageWindow.fromJson(
              item.map((key, value) => MapEntry(key.toString(), value)),
            ),
      ];
    } on Object {
      return const [];
    }
  }
}

class _ManagedProviderEditorPersistenceFailed implements Exception {
  const _ManagedProviderEditorPersistenceFailed();
}

Set<String> _requiredSecretFields(ManagedProviderEditorSchema schema) => {
  for (final field in schema.fields)
    if (field.kind == ManagedProviderEditorFieldKind.secret && field.required)
      field.key,
};

String? _vaultEntryIdOf(ManagedProvider provider) {
  final source = provider.credentialSource;
  if (source is! ManagedProviderOwnSecret) return null;
  final value = source.vaultEntryId?.trim() ?? '';
  return value.isEmpty ? null : value;
}

Future<bool> _existingCredentialHasRequiredSecrets({
  required ManagedProviderSecretStore store,
  required String secretRef,
  required Set<String> fields,
}) async {
  if (fields.isEmpty) return true;
  final ref = secretRef.trim();
  if (ref.isEmpty) return false;
  try {
    final scope = await store.read(ref);
    return fields.every((field) => scope.valueFor(field)?.isNotEmpty ?? false);
  } on Object {
    return false;
  }
}

Future<Map<String, String>> _legacyManagedFields(
  ManagedProviderSecretStore store,
  String secretRef,
) async {
  final ref = secretRef.trim();
  if (ref.isEmpty) return const {};
  try {
    final scope = await store.read(ref);
    return {
      for (final field in scope.fields)
        if ((scope.valueFor(field) ?? '').isNotEmpty)
          field: scope.valueFor(field)!,
    };
  } on Object {
    return const {};
  }
}

Future<bool> _vaultHasRequiredSecrets(
  VaultService vault,
  String vaultEntryId,
  Set<String> fields,
) async {
  if (fields.isEmpty) return true;
  final entryId = vaultEntryId.trim();
  if (entryId.isEmpty) return false;
  try {
    final entry = await vault.get(entryId);
    if (entry == null) return false;
    return fields.every((field) => (entry.fields[field] ?? '').isNotEmpty);
  } on Object {
    return false;
  }
}

class _EmbeddedEditorHeader extends StatelessWidget {
  const _EmbeddedEditorHeader({
    required this.title,
    required this.showDelete,
    required this.deleteEnabled,
    required this.onBack,
    required this.onDelete,
  });

  final String title;
  final bool showDelete;
  final bool deleteEnabled;
  final VoidCallback onBack;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) => Container(
    height: kToolbarHeight,
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor)),
    ),
    child: Row(
      children: [
        IconButton(
          key: const Key('managed-provider-editor-back'),
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          onPressed: onBack,
          icon: const Icon(Icons.arrow_back),
        ),
        Expanded(child: Text(title, style: TpTextStyles.of(context).xl)),
        if (showDelete)
          IconButton(
            key: const Key('managed-provider-delete'),
            tooltip: context.l10n.managedProviders.delete,
            onPressed: deleteEnabled ? onDelete : null,
            icon: const Icon(Icons.delete_outline),
          ),
      ],
    ),
  );
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('managed-provider-editor-error'),
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.errorContainer,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      message,
      style: TpTextStyles.of(
        context,
      ).smColored(Theme.of(context).colorScheme.onErrorContainer),
    ),
  );
}
