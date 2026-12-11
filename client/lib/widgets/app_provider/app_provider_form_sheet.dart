import 'dart:convert';

import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_common/teampilot_common.dart'
    show CredentialActionResult;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';

import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import '../app_toast/app_toast.dart';
import '../tp_password_input.dart';
import '../../cubits/app_provider_cubit.dart';
import '../../cubits/managed_provider_cubit.dart';
import '../../l10n/agent_localization.dart';
import '../../services/cli/cli_display_name.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../services/provider/credential_binding.dart';
import '../../services/vault/vault_ref.dart';
import '../../theme/workspace_surface_layers.dart';
import '../../utils/debounce/debounce.dart';
import 'brand_dropdown_rows.dart';
import '../../pages/vault/vault_secret_reveal.dart';
import 'provider_credential_action_bar.dart';
import 'provider_credential_messages.dart';
import 'provider_models_editor.dart';

enum _ProviderAuthMethod { login, apiKey }

/// What the form hands to its host on Save: the built draft plus the
/// app-provider preset it was built from (the preset id, not a usage entry —
/// hosts use it to provision the matching balance & usage entries).
typedef AppProviderFormSubmit = ({AppProviderConfig draft, String presetId});

class AppProviderFormPage extends StatefulWidget {
  const AppProviderFormPage({
    required this.cli,
    required this.registry,
    required this.onCancel,
    required this.onSaved,
    this.existing,
    this.onCliChanged,
    super.key,
  });

  final AgentId cli;
  final AgentCapabilityCatalog registry;
  final AppProviderConfig? existing;
  final ValueChanged<AgentId>? onCliChanged;
  final VoidCallback onCancel;
  final ValueChanged<AppProviderFormSubmit> onSaved;

  @override
  State<AppProviderFormPage> createState() => _AppProviderFormPageState();
}

class _AppProviderFormPageState extends State<AppProviderFormPage> {
  late final TextEditingController _nameCtl;
  late final TextEditingController _notesCtl;
  late final TextEditingController _websiteCtl;
  late final TextEditingController _apiKeyCtl;
  late final TextEditingController _baseUrlCtl;
  late final TextEditingController _jsonCtl;

  late String _presetId;
  late AppProviderCategory _category;
  late String _credentialLink;
  late String _apiKeyField;
  late String _apiKeyUrl;
  late String _icon;
  late String _iconColor;
  late bool _isOfficial;
  late bool _isPartner;
  late String _partnerPromotionKey;
  late List<String> _endpointCandidates;
  late Map<String, Object?> _config;
  late Map<String, Object?> _extra;
  late CredentialBindingKind _credentialBinding;
  late _ProviderAuthMethod _authMethod;
  late bool _showAdvancedJson;
  String? _prospectiveId;
  String? _prospectiveIdName;
  String? _prospectivePresetId;

  /// Id a form-side credential action wrote credentials for. Once set, the
  /// draft keeps targeting that id: recomputing it after a rename would save
  /// the row under an id whose credential store was never written.
  String? _pinnedProviderId;

  /// Set after a successful credential action on an entry that is not saved
  /// yet. Credential IO is keyed by provider id, not by a catalog row, so the
  /// badge and the saved row read the result here until Save persists it.
  var _credentialReady = false;
  var _credentialUpdatedAt = 0;

  bool get _isEditing => widget.existing != null;

  ProviderCapability _formCap([BuildContext? context]) {
    final cap = widget.registry.capability<ProviderCapability>(widget.cli);
    assert(cap != null, '${widget.cli.value} missing ProviderCapability');
    return cap!;
  }

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    final formCap = _formCap();
    _nameCtl = TextEditingController(text: e?.name ?? '');
    _notesCtl = TextEditingController(text: e?.notes ?? '');
    _websiteCtl = TextEditingController(text: e?.websiteUrl ?? '');
    _apiKeyCtl = TextEditingController(text: _isEditing ? '' : e?.apiKey ?? '');
    _baseUrlCtl = TextEditingController(text: e?.baseUrl ?? '');
    _presetId = _initialPresetId(formCap, e);
    _category = e?.category ?? AppProviderCategory.custom;
    _credentialLink = e?.credentialLink ?? '';
    _apiKeyField = formCap.normalizeApiKeyField(e?.apiKeyField);
    _apiKeyUrl = e?.apiKeyUrl ?? '';
    _icon = e?.icon ?? '';
    _iconColor = e?.iconColor ?? '';
    _isOfficial = e?.isOfficial ?? false;
    _isPartner = e?.isPartner ?? false;
    _partnerPromotionKey = e?.partnerPromotionKey ?? '';
    _endpointCandidates = e?.endpointCandidates.toList() ?? const [];
    _config = Map<String, Object?>.from(e?.config ?? formCap.defaultConfig());
    _credentialBinding = e != null
        ? resolveCredentialBinding(e, registry: widget.registry)
        : CredentialBindingKind.linked;
    _authMethod = _initialAuthMethod(e);
    _extra = formCap.extraFromExisting(e);
    _showAdvancedJson = false;
    _jsonCtl = TextEditingController(
      text: e != null
          ? const JsonEncoder.withIndent('  ').convert(e.toJson())
          : '{}',
    );
    if (e == null) {
      // A new provider starts on the CLI's first preset (its official row)
      // instead of a blank custom draft, so the form opens pre-filled.
      final preset = formCap.presets
          .where((p) => p.id == _presetId)
          .firstOrNull;
      if (preset != null) _applyPresetFields(formCap, preset);
    }
  }

  @override
  void didUpdateWidget(covariant AppProviderFormPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cli != widget.cli) {
      _syncStateForCli();
    }
  }

  void _syncStateForCli() {
    final formCap = _formCap();
    // Land on the new CLI's matching preset (or its first preset) so a CLI
    // switch never leaves the form labelled Custom with stale field values.
    final preset =
        formCap.presets.where((p) => p.id == _presetId).firstOrNull ??
        formCap.presets.firstOrNull;
    if (preset != null) {
      _presetId = preset.id;
      _applyPresetFields(formCap, preset);
    } else {
      _resetToCustomDraft(formCap);
    }
    _prospectiveId = null;
    _prospectiveIdName = null;
    _prospectivePresetId = null;
    // A credential action on the previous CLI wrote into that CLI's store.
    _pinnedProviderId = null;
    _credentialReady = false;
    _credentialUpdatedAt = 0;
  }

  @override
  void dispose() {
    _nameCtl.dispose();
    _notesCtl.dispose();
    _websiteCtl.dispose();
    _apiKeyCtl.dispose();
    _baseUrlCtl.dispose();
    _jsonCtl.dispose();
    super.dispose();
  }

  void _applyPreset(String presetId) {
    if (presetId == 'custom') {
      final formCap = _formCap();
      setState(() => _resetToCustomDraft(formCap));
      return;
    }
    final formCap = _formCap();
    final preset = formCap.presets.where((p) => p.id == presetId).firstOrNull;
    if (preset == null) return;
    setState(() {
      _presetId = presetId;
      _prospectiveId = null;
      _prospectivePresetId = null;
      _applyPresetFields(formCap, preset);
      _jsonCtl.text = const JsonEncoder.withIndent(
        '  ',
      ).convert(_buildNormalDraft().toJson());
    });
  }

  /// Copies [preset]'s template onto the form controllers. Callers own the
  /// rebuild boundary.
  void _applyPresetFields(
    ProviderCapability formCap,
    AppProviderPreset preset,
  ) {
    final t = preset.template;
    _category = t.category;
    _apiKeyField = t.apiKeyField;
    _apiKeyUrl = t.apiKeyUrl;
    _icon = t.icon;
    _iconColor = t.iconColor;
    _isOfficial = t.isOfficial;
    _isPartner = t.isPartner;
    _partnerPromotionKey = t.partnerPromotionKey;
    _endpointCandidates = t.endpointCandidates.toList();
    _config = Map<String, Object?>.from(t.config);
    _extra = formCap.extraFromPreset(preset);
    _nameCtl.text = t.name;
    _websiteCtl.text = t.websiteUrl;
    _baseUrlCtl.text = t.baseUrl;
  }

  /// Resets the form to a blank custom draft. Used when the user picks Custom
  /// and when a CLI switch lands on a CLI without presets. Callers own the
  /// rebuild boundary.
  void _resetToCustomDraft(ProviderCapability formCap) {
    _presetId = 'custom';
    _prospectiveId = null;
    _prospectiveIdName = null;
    _prospectivePresetId = null;
    _category = AppProviderCategory.custom;
    _credentialLink = '';
    _apiKeyField = formCap.defaultApiKeyField();
    _apiKeyUrl = '';
    _icon = '';
    _iconColor = '';
    _isOfficial = false;
    _isPartner = false;
    _partnerPromotionKey = '';
    _endpointCandidates = const [];
    _config = Map<String, Object?>.from(formCap.defaultConfig());
    _extra = const {};
    _nameCtl.clear();
    _websiteCtl.clear();
    _baseUrlCtl.clear();
    _apiKeyCtl.clear();
    _jsonCtl.text = '{}';
  }

  ProviderFormInput _formInput() {
    return ProviderFormInput(
      baseUrl: _baseUrlCtl.text,
      apiKeyField: _apiKeyField,
      config: _config,
      extra: _extra,
    );
  }

  /// Final id for a new provider row, resolved once per name so credential
  /// login inside the add form targets this row — never an existing row that
  /// already owns the base slug (e.g. a second official preset row must get
  /// `openai-official-2`, not clobber `openai-official`).
  String _prospectiveIdForNewRow() {
    final name = _nameCtl.text.trim();
    if (_prospectiveId == null ||
        _prospectiveIdName != name ||
        _prospectivePresetId != _presetId) {
      final cubit = context.read<AppProviderCubit>();
      final existing = cubit.state
          .providersFor(widget.cli)
          .map((p) => p.id)
          .toList(growable: false);
      _prospectiveId = AppProviderCubit.prospectiveIdForNewProvider(
        presetId: _presetId,
        presets: _formCap(context).presets,
        displayName: name,
        existingIds: existing,
      );
      _prospectiveIdName = name;
      _prospectivePresetId = _presetId;
    }
    return _prospectiveId!;
  }

  String _resolvedId() =>
      widget.existing?.id ?? _pinnedProviderId ?? _prospectiveIdForNewRow();

  AppProviderConfig _buildNormalDraft() {
    final name = _nameCtl.text.trim();
    final baseId = _resolvedId();
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final config = _formCap().buildConfig(_formInput());
    var draft = AppProviderConfig(
      id: baseId,
      cli: widget.cli,
      name: name,
      notes: _notesCtl.text.trim(),
      websiteUrl: _websiteCtl.text.trim(),
      apiKeyUrl: _apiKeyUrl,
      category: _category,
      credentialLink: _credentialLink,
      // A linked row reads its key from the referenced managed entry; the
      // draft never carries a resolved key so persistence stays clean.
      apiKey: _apiKeyCtl.text.trim(),
      apiKeyField: _apiKeyField,
      baseUrl: _baseUrlCtl.text.trim(),
      icon: _icon,
      iconColor: _iconColor,
      isOfficial: _isOfficial,
      isPartner: _isPartner,
      partnerPromotionKey: _partnerPromotionKey,
      endpointCandidates: _endpointCandidates,
      config: config,
      createdAt: widget.existing?.createdAt ?? now,
      updatedAt: now,
      credentialStatus:
          widget.existing?.credentialStatus ??
          (_credentialReady ? 'ready' : 'missing'),
      credentialUpdatedAt:
          widget.existing?.credentialUpdatedAt ?? _credentialUpdatedAt,
      unknownFields: widget.existing?.unknownFields ?? const {},
    );
    final bindingCap = widget.registry.capability<ProviderCapability>(
      widget.cli,
    );
    if (bindingCap != null &&
        bindingCap.supportsCredentialBinding &&
        bindingCap.appliesTo(draft)) {
      draft = draft.copyWith(
        config: bindingCap.withBinding(draft.config, _credentialBinding),
      );
    }
    if (_authMethod == _ProviderAuthMethod.login &&
        bindingCap != null &&
        bindingCap.appliesTo(draft) &&
        !bindingCap.hidesApiKeyFields(draft)) {
      // Login is the only credential this save keeps. An empty key must
      // replace a stored one, or launch keeps using the key.
      draft = draft.copyWith(
        apiKey: '',
        credentialLink: '',
        replaceApiKey: true,
      );
    }
    // A saved API key is a complete credential, so the row must not keep
    // showing the "unauthenticated" badge just because no sign-in ran.
    if (draft.apiKey.trim().isNotEmpty) {
      draft = draft.copyWith(credentialStatus: 'ready');
    }
    return draft;
  }

  _ProviderAuthMethod _initialAuthMethod(AppProviderConfig? existing) {
    if (existing == null) return _ProviderAuthMethod.login;
    if (existing.apiKey.trim().isNotEmpty ||
        existing.credentialLink.trim().isNotEmpty) {
      return _ProviderAuthMethod.apiKey;
    }
    return _ProviderAuthMethod.login;
  }

  AppProviderConfig _credentialProvider(AppProviderState state) {
    final draft = _buildNormalDraft();
    final saved = state
        .providersFor(widget.cli)
        .where((p) => p.id == draft.id)
        .firstOrNull;
    return saved ?? draft;
  }

  /// Mirrors the sign-in result locally so the credential bar shows it before
  /// Save creates the row.
  void _onCredentialActionCompleted(
    CredentialActionResult result,
    ProviderCredentialActionKind kind,
  ) {
    if (!result.ok || widget.existing != null || !mounted) return;
    setState(() {
      switch (kind) {
        case ProviderCredentialActionKind.login:
        case ProviderCredentialActionKind.importGlobal:
        case ProviderCredentialActionKind.importFile:
        case ProviderCredentialActionKind.importDirectory:
          _credentialReady = true;
          _credentialUpdatedAt = DateTime.now().millisecondsSinceEpoch;
        case ProviderCredentialActionKind.revoke:
          _credentialReady = false;
          _credentialUpdatedAt = 0;
      }
    });
  }

  AppProviderConfig? _buildResult() {
    if (_showAdvancedJson) {
      try {
        final decoded = jsonDecode(_jsonCtl.text);
        if (decoded is! Map) return null;
        return AppProviderConfig.fromJson(
          Map<String, Object?>.from(decoded),
          cliFallback: widget.cli,
        ).copyWith(cli: widget.cli);
      } on Object {
        return null;
      }
    }

    if (_nameCtl.text.trim().isEmpty) return null;
    return _buildNormalDraft();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final formCap = _formCap(context);
    final presetItems = [...formCap.presets.map((p) => p.id), 'custom'];

    return Material(
      color: cs.workspaceCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: cs.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 10, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _isEditing ? l10n.edit.provider : l10n.addProvider,
                    style: TpTextStyles.of(context).lg,
                  ),
                ),
                if (!_isEditing && widget.onCliChanged != null)
                  SizedBox(
                    width: 180,
                    child: TpSelect<AgentId>(
                      items: widget.registry.all
                          .map((definition) => definition.id)
                          .toList(),
                      initialItem: widget.cli,
                      itemLabel: (cli) =>
                          cliDisplayName(cli, l10n, registry: widget.registry),
                      itemBuilder: (context, cli) => cliDropdownRow(
                        context,
                        cli: cli,
                        label: cliDisplayName(
                          cli,
                          l10n,
                          registry: widget.registry,
                        ),
                      ),
                      onChanged: (cli) {
                        if (cli != null && cli != widget.cli) {
                          widget.onCliChanged?.call(cli);
                        }
                      },
                    ),
                  ),
                TpIconButton(
                  icon: Icons.close,
                  tooltip: l10n.cancel,
                  onTap: widget.onCancel,
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              children: [
                Text(
                  l10n.appProvider.presetLabel,
                  style: TpTextStyles.of(context).mdSnug,
                ),
                const SizedBox(height: 8),
                TpSelect<String>(
                  key: ValueKey('app-provider-preset-${widget.cli.value}'),
                  items: presetItems,
                  initialItem: _effectiveItem(_presetId, presetItems),
                  itemLabel: (id) {
                    if (id == 'custom') return l10n.appProvider.presetCustom;
                    final preset = formCap.presets
                        .where((p) => p.id == id)
                        .firstOrNull;
                    return preset?.label ?? id;
                  },
                  itemBuilder: (context, id) {
                    if (id == 'custom') {
                      return Text(l10n.appProvider.presetCustom);
                    }
                    final preset = formCap.presets
                        .where((p) => p.id == id)
                        .firstOrNull;
                    final label = preset?.label ?? id;
                    return providerDropdownRow(
                      context,
                      label: label,
                      provider: preset?.template,
                    );
                  },
                  onChanged: (id) {
                    if (id != null) _applyPreset(id);
                  },
                ),
                const SizedBox(height: 14),
                if (!_showAdvancedJson && _offersLoginOrApiKey(context)) ...[
                  ..._labeledControl(
                    label: l10n.appProvider.authMethod,
                    field: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TpSegmentedControl(
                        key: const Key('app-provider-auth-method'),
                        totalSwitches: 2,
                        initialLabelIndex:
                            _authMethod == _ProviderAuthMethod.login ? 0 : 1,
                        labels: [l10n.provider.credentialsLogin, l10n.apiKey],
                        onToggle: (index) {
                          if (index == null) return;
                          setState(() {
                            _authMethod = index == 0
                                ? _ProviderAuthMethod.login
                                : _ProviderAuthMethod.apiKey;
                          });
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    l10n.appProvider.authMethodHint,
                    style: TpTextStyles.of(context).sm.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (_authMethod == _ProviderAuthMethod.apiKey) ...[
                    const SizedBox(height: 12),
                    ..._apiKeyControls(context),
                  ],
                  const SizedBox(height: 12),
                ],
                if (!_showAdvancedJson && _showsLoginActions(context)) ...[
                  if (_showsCredentialBinding(context)) ...[
                    formCap.buildCredentialBindingSection(
                      context,
                      ProviderCredentialBindingSectionProps(
                        value: _credentialBinding,
                        title: providerCredentialBindingText(
                          context.l10n,
                          widget.cli,
                          formCap,
                          'credentialBinding',
                          registry: widget.registry,
                        ),
                        linkedLabel: providerCredentialBindingText(
                          context.l10n,
                          widget.cli,
                          formCap,
                          'credentialBindingLinked',
                          registry: widget.registry,
                        ),
                        isolatedLabel: providerCredentialBindingText(
                          context.l10n,
                          widget.cli,
                          formCap,
                          'credentialBindingIsolated',
                          registry: widget.registry,
                        ),
                        linkedHint: providerCredentialBindingHintText(
                          context.l10n,
                          widget.cli,
                          'credentialBindingLinkedHint',
                          registry: widget.registry,
                        ),
                        isolatedHint: providerCredentialBindingHintText(
                          context.l10n,
                          widget.cli,
                          'credentialBindingIsolatedHint',
                          registry: widget.registry,
                        ),
                        onChanged: (binding) {
                          setState(() => _credentialBinding = binding);
                        },
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  BlocBuilder<AppProviderCubit, AppProviderState>(
                    builder: (context, state) {
                      return ProviderCredentialActionBar(
                        provider: _credentialProvider(state),
                        // Credential IO binds to the provider id's isolated
                        // store, so a login on the add form needs no catalog
                        // row; Save creates it. Editing keeps the old path
                        // because the row already exists.
                        persistProvider: widget.existing != null,
                        ensureSaved: widget.existing == null
                            ? () async {
                                final draft = _buildNormalDraft();
                                if (draft.name.trim().isEmpty) return null;
                                // Pin the id the credentials land in so a
                                // later rename saves the same row.
                                _pinnedProviderId = draft.id;
                                return draft;
                              }
                            : () async {
                                final next = _buildNormalDraft();
                                if (next.name.trim().isEmpty) return null;
                                final cubit = context.read<AppProviderCubit>();
                                await cubit.upsertProvider(next);
                                final saved = cubit.state
                                    .providersFor(widget.cli)
                                    .where((p) => p.id == next.id)
                                    .firstOrNull;
                                // Credential IO just persisted this row. Pin
                                // its id so a later Save updates it instead of
                                // recomputing a fresh id whose credentials were
                                // never written.
                                _pinnedProviderId = saved?.id ?? next.id;
                                return saved ?? next;
                              },
                        onActionCompleted: _onCredentialActionCompleted,
                      );
                    },
                  ),
                  const SizedBox(height: 14),
                ],
                Material(
                  color: Colors.transparent,
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(l10n.appProvider.advancedJson),
                    value: _showAdvancedJson,
                    onChanged: (v) {
                      setState(() {
                        if (v) {
                          _jsonCtl.text = const JsonEncoder.withIndent(
                            '  ',
                          ).convert(_buildNormalDraft().toJson());
                        }
                        _showAdvancedJson = v;
                      });
                    },
                  ),
                ),
                const SizedBox(height: 20),
                if (_showAdvancedJson)
                  Builder(
                    builder: (context) {
                      final bodyStyle = TpTextStyles.of(context).md;
                      return TpTextarea(
                        controller: _jsonCtl,
                        minHeight: tpTextareaHeightForLines(
                          bodyStyle,
                          lines: 16,
                        ),
                        maxHeight: tpTextareaHeightForLines(
                          bodyStyle,
                          lines: 28,
                        ),
                        decoration: const InputDecoration(),
                      );
                    },
                  )
                else ...[
                  ..._labeledControl(
                    label: l10n.appProvider.displayName,
                    field: TpInput(
                      key: const Key('app-provider-name'),
                      controller: _nameCtl,
                      onChanged: (_) => setState(() {
                        _prospectiveId = null;
                      }),
                    ),
                  ),
                  const SizedBox(height: 12),
                  ..._labeledControl(
                    label: l10n.appProvider.website,
                    field: TpInput(controller: _websiteCtl),
                  ),
                  const SizedBox(height: 12),
                  ..._labeledControl(
                    label: l10n.notes,
                    field: Builder(
                      builder: (context) {
                        final bodyStyle = TpTextStyles.of(context).md;
                        return TpTextarea(
                          controller: _notesCtl,
                          minHeight: tpTextareaHeightForLines(
                            bodyStyle,
                            lines: 2,
                          ),
                          maxHeight: tpTextareaHeightForLines(
                            bodyStyle,
                            lines: 4,
                          ),
                        );
                      },
                    ),
                  ),
                  if (_showsStandaloneApiKeyField(context)) ...[
                    const SizedBox(height: 12),
                    ..._apiKeyControls(context),
                  ],
                  if (_showsBaseUrlField(context)) ...[
                    const SizedBox(height: 12),
                    ..._labeledControl(
                      label: l10n.baseUrl,
                      field: TpInput(controller: _baseUrlCtl),
                    ),
                  ],
                  const SizedBox(height: 12),
                  formCap.buildExtraSection(
                    context,
                    ProviderFormSectionProps(
                      config: _config,
                      apiKeyField: _apiKeyField,
                      baseUrl: _baseUrlCtl.text,
                      extra: _extra,
                      onExtraChanged: (next) => setState(() => _extra = next),
                      onApiKeyFieldChanged: (value) =>
                          setState(() => _apiKeyField = value),
                    ),
                  ),
                  if (_showsModelCatalog(context)) ...[
                    const SizedBox(height: 12),
                    ProviderModelsEditor(
                      cli: widget.cli,
                      draftProvider: _buildNormalDraft,
                      models: _config['models'] is Map
                          ? Map<String, Object?>.from(_config['models'] as Map)
                          : null,
                      onChanged: (models) => setState(() {
                        if (models.isEmpty) {
                          _config = Map<String, Object?>.from(_config)
                            ..remove('models');
                        } else {
                          _config = {..._config, 'models': models};
                        }
                      }),
                    ),
                  ],
                ],
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: widget.onCancel,
                      child: Text(l10n.cancel),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: throttledOnPressed(
                        'app_provider_form_save',
                        () {
                          final result = _buildResult();
                          if (result == null) {
                            AppToast.show(
                              context,
                              message: l10n.invalidJson,
                              variant: TpToastVariant.error,
                            );
                            return;
                          }
                          widget.onSaved((draft: result, presetId: _presetId));
                        },
                      ),
                      icon: Icon(Icons.check),
                      label: Text(l10n.save),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  bool _usesCredentialSetup(BuildContext context) {
    final capability = widget.registry.capability<ProviderCapability>(
      widget.cli,
    );
    if (capability == null) return false;
    final draft = _buildNormalDraft();
    if (capability.appliesTo(draft)) return true;
    final existing = widget.existing;
    return existing != null && capability.appliesTo(existing);
  }

  /// Login and an API key are both available. The form shows one at a time.
  bool _offersLoginOrApiKey(BuildContext context) {
    final capability = widget.registry.capability<ProviderCapability>(
      widget.cli,
    );
    if (capability == null) return false;
    final draft = _buildNormalDraft();
    return capability.appliesTo(draft) && !capability.hidesApiKeyFields(draft);
  }

  bool _showsLoginActions(BuildContext context) {
    if (!_usesCredentialSetup(context)) return false;
    if (!_offersLoginOrApiKey(context)) return true;
    return _authMethod == _ProviderAuthMethod.login;
  }

  /// API key field for rows that do not also offer login. The dual-choice
  /// row draws the field next to the authentication control.
  bool _showsStandaloneApiKeyField(BuildContext context) {
    if (_hidesApiKeyFields(context)) return false;
    return !_offersLoginOrApiKey(context);
  }

  List<Widget> _apiKeyControls(BuildContext context) {
    final l10n = context.l10n;
    return [
      if (_canPickCredentialLink) _buildCredentialLinkPicker(context),
      if (_credentialLink.isNotEmpty &&
          vaultEntryIdFromCredentialLink(_credentialLink) == null)
        _LinkedCredentialChip(entryName: _linkedEntryName(context))
      else
        ..._labeledControl(
          label: l10n.apiKey,
          field: TpPasswordInput(
            controller: _apiKeyCtl,
            onReveal: () => revealVaultSecret(
              context,
              vaultEntryIdFromCredentialLink(_credentialLink),
              'apiKey',
            ),
            decoration: InputDecoration(
              hintText: _isEditing ? l10n.appProvider.apiKeyEditHint : null,
            ),
          ),
        ),
    ];
  }

  List<Widget> _labeledControl({required String label, required Widget field}) {
    return [_FieldLabel(label), const SizedBox(height: 8), field];
  }

  bool _showsCredentialBinding(BuildContext context) {
    final capability = widget.registry.capability<ProviderCapability>(
      widget.cli,
    );
    if (capability == null) return false;
    return capability.supportsCredentialBinding &&
        capability.appliesTo(_buildNormalDraft());
  }

  /// Official account presets are not custom gateways, even when they also
  /// accept an API key. An empty base URL is the account row; a filled one
  /// (Azure) is still an endpoint the user has to set.
  bool _isOfficialAccountPreset() =>
      _isOfficial && _baseUrlCtl.text.trim().isEmpty;

  bool _showsBaseUrlField(BuildContext context) {
    if (_hidesApiKeyFields(context)) return false;
    return !_isOfficialAccountPreset();
  }

  /// The inline model list is the Claude tier editor for a custom endpoint.
  /// Other CLIs either own a separate models panel or do not use the list.
  bool _showsModelCatalog(BuildContext context) {
    if (_hidesApiKeyFields(context)) return false;
    final capability = widget.registry.capability<ProviderCapability>(
      widget.cli,
    );
    return capability?.supportsModelTiers == true;
  }

  bool _hidesApiKeyFields(BuildContext context) {
    final capability = widget.registry.capability<ProviderCapability>(
      widget.cli,
    );
    if (capability == null) return false;
    final draft = _buildNormalDraft();
    if (capability.hidesApiKeyFields(draft)) return true;
    final existing = widget.existing;
    return existing != null && capability.hidesApiKeyFields(existing);
  }

  /// The credential-link picker is offered for apiKey-class drafts only
  /// (third-party / aggregator / cn-official categories).
  bool get _canPickCredentialLink =>
      _category == AppProviderCategory.thirdParty ||
      _category == AppProviderCategory.aggregator ||
      _category == AppProviderCategory.cnOfficial;

  /// Null when no ManagedProviderCubit is in scope (e.g. narrow test wraps).
  ManagedProviderCubit? _managedCubitOf(BuildContext context) {
    try {
      return context.read<ManagedProviderCubit>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  /// (managed entry id, label) options: own key first, then every
  /// secret-backed balance/usage entry. Entries that link back to THIS
  /// provider row (cycle) are excluded.
  List<(String, String)> _credentialLinkOptions(BuildContext context) {
    final l10n = context.l10n;
    final managed =
        _managedCubitOf(context)?.state.providers ?? const <ManagedProvider>[];
    final ownId = widget.existing?.id ?? '';
    final options = <(String, String)>[
      ('', l10n.appProvider.credentialLinkOwnKey),
    ];
    for (final entry in managed) {
      final entrySource = entry.credentialSource;
      if (entrySource is! ManagedProviderOwnSecret) continue;
      final ref = entrySource.secretRef.trim();
      final vaultEntryId = entrySource.vaultEntryId?.trim() ?? '';
      if (ref.isEmpty && vaultEntryId.isEmpty) continue;
      if (entry.kind != ManagedProviderKind.apiBalance &&
          entry.kind != ManagedProviderKind.customHttp) {
        continue;
      }
      final backLink = entry.credentialSource;
      // Ids are per-CLI catalogs: both cli and id must match for a cycle.
      if (backLink is ManagedProviderLinkedProvider &&
          backLink.cli == widget.cli &&
          backLink.providerId == ownId) {
        continue;
      }
      options.add((entry.id, entry.name));
    }
    return options;
  }

  Widget _buildCredentialLinkPicker(BuildContext context) {
    final options = _credentialLinkOptions(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.l10n.appProvider.credentialLinkMode,
          style: TpTextStyles.of(context).smSemibold,
        ),
        const SizedBox(height: 6),
        TpSelect<String>(
          key: const Key('app-provider-credential-link'),
          items: [for (final option in options) option.$1],
          initialItem: _credentialLink,
          itemLabel: (value) {
            for (final option in options) {
              if (option.$1 == value) return option.$2;
            }
            if (vaultEntryIdFromCredentialLink(value) != null) {
              return context.l10n.vault.storedInVault;
            }
            return value;
          },
          onChanged: (value) {
            setState(() {
              _credentialLink = value ?? '';
              if (_credentialLink.isNotEmpty) _apiKeyCtl.clear();
            });
          },
          decoration: TpSelectDecorations.themed(context),
          overlayHeight: kTpSelectDefaultOverlayHeight,
        ),
      ],
    );
  }

  /// Display name of the linked managed entry ('' when it vanished).
  String _linkedEntryName(BuildContext context) {
    final link = _credentialLink.trim();
    if (link.isEmpty) return '';
    final vaultEntryId = vaultEntryIdFromCredentialLink(link);
    if (vaultEntryId != null) {
      return context.l10n.vault.storedInVault;
    }
    final entry = _managedCubitOf(
      context,
    )?.state.providers.where((e) => e.id == link).firstOrNull;
    return entry?.name ?? '';
  }
}

/// Read-only summary of a managed-entry credential reference shown in place
/// of the apiKey input.
class _LinkedCredentialChip extends StatelessWidget {
  const _LinkedCredentialChip({required this.entryName});

  final String entryName;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      key: const Key('app-provider-credential-link-chip'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Row(
        children: [
          Icon(
            Icons.link_outlined,
            size: context.tpIconSizes.md,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              entryName.isEmpty
                  ? l10n.appProvider.credentialLinkEmpty
                  : l10n.appProvider.credentialLinkedTo(entry: entryName),
              style: TpTextStyles.of(context).sm,
            ),
          ),
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Text(text, style: TpTextStyles.of(context).mdSnug),
    );
  }
}

T _effectiveItem<T>(T value, List<T> items) {
  return items.contains(value) ? value : items.first;
}

String _initialPresetId(
  ProviderCapability formCap,
  AppProviderConfig? existing,
) {
  if (existing == null) {
    return formCap.presets.isNotEmpty ? formCap.presets.first.id : 'custom';
  }
  for (final preset in formCap.presets) {
    if (preset.id == existing.id) return preset.id;
  }
  return 'custom';
}
