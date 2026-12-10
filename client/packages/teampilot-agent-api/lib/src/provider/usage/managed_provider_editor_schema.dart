import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';

import 'managed_provider.dart';

enum ManagedProviderEditorSection {
  basics,
  query,
  credentials,
  display,
  advanced,
}

enum ManagedProviderEditorFieldKind { text, secret, url, json, integer, toggle }

@immutable
class ManagedProviderEditorField extends Equatable {
  const ManagedProviderEditorField({
    required this.key,
    required this.kind,
    required this.required,
    this.defaultValue,
    this.readOnly = false,
  });

  final String key;
  final ManagedProviderEditorFieldKind kind;
  final bool required;
  final String? defaultValue;
  final bool readOnly;

  @override
  List<Object?> get props => [key, kind, required, defaultValue, readOnly];
}

/// Declarative description of the managed-provider editor for one entry.
///
/// A preset may ship its own schema (a package knows which fields its query
/// engine needs); otherwise [ManagedProviderEditorSchema.fromProvider] derives
/// a generic one from the entry's shape. The app renders it and never
/// special-cases an agent.
@immutable
class ManagedProviderEditorSchema extends Equatable {
  const ManagedProviderEditorSchema({
    required this.sections,
    required this.fields,
    required this.firstQuery,
  });

  final Set<ManagedProviderEditorSection> sections;
  final List<ManagedProviderEditorField> fields;

  /// Run one query right after the entry is first saved.
  final bool firstQuery;

  bool hasSection(ManagedProviderEditorSection section) =>
      sections.contains(section);

  bool hasField(String key) => fields.any((field) => field.key == key);

  ManagedProviderEditorField? fieldFor(String key) {
    for (final field in fields) {
      if (field.key == key) return field;
    }
    return null;
  }

  /// Whether the field is part of the schema and user-editable in the UI.
  bool isFieldEditable(String key) {
    final field = fieldFor(key);
    return field != null && !field.readOnly;
  }

  bool get hasEditableAdvancedFields =>
      isFieldEditable('kind') || isFieldEditable('queryId');

  ManagedProviderEditorSchema withFirstQuery(bool value) =>
      ManagedProviderEditorSchema(
        sections: sections,
        fields: fields,
        firstQuery: value,
      );

  static ManagedProviderEditorSchema fromProvider(ManagedProvider provider) {
    final usesHttpEditor = _usesHttpEditor(provider);
    final hasQuery =
        usesHttpEditor || _hasEndpointDeclaration(provider.endpointConfig);
    final sections = <ManagedProviderEditorSection>{
      ManagedProviderEditorSection.basics,
      if (hasQuery) ManagedProviderEditorSection.query,
      ManagedProviderEditorSection.credentials,
      ManagedProviderEditorSection.display,
      ManagedProviderEditorSection.advanced,
    };
    final fields = <ManagedProviderEditorField>[
      ManagedProviderEditorField(
        key: 'name',
        kind: ManagedProviderEditorFieldKind.text,
        required: true,
        defaultValue: _defaultText(provider.name),
      ),
      ManagedProviderEditorField(
        key: 'kind',
        kind: ManagedProviderEditorFieldKind.text,
        required: true,
        defaultValue: provider.kind.value,
        readOnly: provider.kind != ManagedProviderKind.customHttp,
      ),
      ManagedProviderEditorField(
        key: 'queryId',
        kind: ManagedProviderEditorFieldKind.text,
        required: true,
        defaultValue: _defaultText(provider.queryId),
        readOnly: provider.kind != ManagedProviderKind.customHttp,
      ),
      if (hasQuery)
        ..._queryFields(
          provider.endpointConfig,
          metadataEditable: provider.kind == ManagedProviderKind.customHttp,
        ),
      ..._credentialFields(
        provider,
        exposeHttpCredentialMetadata: usesHttpEditor,
      ),
      ..._displayFields(provider.displayConfig),
      ManagedProviderEditorField(
        key: 'enabled',
        kind: ManagedProviderEditorFieldKind.toggle,
        required: false,
        defaultValue: provider.enabled.toString(),
      ),
    ];
    return ManagedProviderEditorSchema(
      sections: Set.unmodifiable(sections),
      fields: List.unmodifiable(fields),
      firstQuery: false,
    );
  }

  @override
  List<Object?> get props => [sections, fields, firstQuery];
}

List<ManagedProviderEditorField> _queryFields(
  ManagedProviderEndpointConfig endpoint, {
  required bool metadataEditable,
}) {
  return [
    ManagedProviderEditorField(
      key: 'endpointConfig.url',
      kind: ManagedProviderEditorFieldKind.url,
      required: true,
      defaultValue: _defaultText(endpoint.url),
    ),
    ManagedProviderEditorField(
      key: 'endpointConfig.method',
      kind: ManagedProviderEditorFieldKind.text,
      required: true,
      defaultValue: _defaultText(endpoint.method),
    ),
    ManagedProviderEditorField(
      key: 'endpointConfig.responsePath',
      kind: ManagedProviderEditorFieldKind.text,
      required: false,
      defaultValue: _defaultText(endpoint.responsePath),
    ),
    ManagedProviderEditorField(
      key: 'endpointConfig.body',
      kind: ManagedProviderEditorFieldKind.json,
      required: false,
      defaultValue: _defaultJson(endpoint.body),
    ),
    ManagedProviderEditorField(
      key: 'endpointConfig.headers',
      kind: ManagedProviderEditorFieldKind.json,
      required: false,
      defaultValue: _defaultJson(
        endpoint.headers.map((key, value) => MapEntry(key, value)),
      ),
    ),
    ManagedProviderEditorField(
      key: 'endpointConfig.credentialTemplate',
      kind: ManagedProviderEditorFieldKind.text,
      required: false,
      defaultValue: _defaultText(endpoint.credentialTemplate),
      readOnly: !metadataEditable,
    ),
    ManagedProviderEditorField(
      key: 'endpointConfig.windows',
      kind: ManagedProviderEditorFieldKind.json,
      required: false,
      defaultValue: endpoint.windows.isEmpty
          ? null
          : jsonEncode(
              endpoint.windows.map((window) => window.toJson()).toList(),
            ),
    ),
  ];
}

List<ManagedProviderEditorField> _credentialFields(
  ManagedProvider provider, {
  required bool exposeHttpCredentialMetadata,
}) {
  final endpoint = provider.endpointConfig;
  final metadataEditable = provider.kind == ManagedProviderKind.customHttp;
  final fields = <ManagedProviderEditorField>[];
  final usesOwnSecret = provider.credentialSource is ManagedProviderOwnSecret;
  final includeSecretField =
      usesOwnSecret &&
      endpoint.credentialField != null &&
      endpoint.credentialField!.isNotEmpty;
  if (includeSecretField) {
    fields.add(
      ManagedProviderEditorField(
        key: endpoint.credentialField!,
        kind: ManagedProviderEditorFieldKind.secret,
        required: true,
      ),
    );
  }
  final includeAllMetadata = exposeHttpCredentialMetadata;
  if (includeAllMetadata ||
      endpoint.credentialName != null && endpoint.credentialName!.isNotEmpty) {
    fields.add(
      ManagedProviderEditorField(
        key: 'endpointConfig.credentialName',
        kind: ManagedProviderEditorFieldKind.text,
        required: false,
        defaultValue: _defaultText(endpoint.credentialName),
        readOnly: !metadataEditable,
      ),
    );
  }
  if (includeAllMetadata || includeSecretField) {
    fields.add(
      ManagedProviderEditorField(
        key: 'endpointConfig.credentialField',
        kind: ManagedProviderEditorFieldKind.text,
        required: false,
        defaultValue: _defaultText(endpoint.credentialField),
        readOnly: !metadataEditable,
      ),
    );
  }
  if (includeAllMetadata || endpoint.credentialPlacement != 'header') {
    fields.add(
      ManagedProviderEditorField(
        key: 'endpointConfig.credentialPlacement',
        kind: ManagedProviderEditorFieldKind.text,
        required: false,
        defaultValue: _defaultText(endpoint.credentialPlacement),
        readOnly: !metadataEditable,
      ),
    );
  }
  if (includeAllMetadata ||
      endpoint.credentialPrefix != null &&
          endpoint.credentialPrefix!.isNotEmpty) {
    fields.add(
      ManagedProviderEditorField(
        key: 'endpointConfig.credentialPrefix',
        kind: ManagedProviderEditorFieldKind.text,
        required: false,
        defaultValue: _defaultText(endpoint.credentialPrefix),
        readOnly: !metadataEditable,
      ),
    );
  }
  return fields;
}

List<ManagedProviderEditorField> _displayFields(
  ManagedProviderDisplayConfig display,
) => [
  ManagedProviderEditorField(
    key: 'displayConfig.currency',
    kind: ManagedProviderEditorFieldKind.text,
    required: false,
    defaultValue: _defaultText(display.currency),
  ),
  ManagedProviderEditorField(
    key: 'displayConfig.unit',
    kind: ManagedProviderEditorFieldKind.text,
    required: false,
    defaultValue: _defaultText(display.unit),
  ),
  ManagedProviderEditorField(
    key: 'displayConfig.decimalPlaces',
    kind: ManagedProviderEditorFieldKind.integer,
    required: false,
    defaultValue: display.decimalPlaces?.toString(),
  ),
  ManagedProviderEditorField(
    key: 'displayConfig.showPercent',
    kind: ManagedProviderEditorFieldKind.toggle,
    required: false,
    defaultValue: display.showPercent.toString(),
  ),
];

bool _usesHttpEditor(ManagedProvider provider) =>
    provider.queryId == 'http-json' ||
    provider.kind == ManagedProviderKind.customHttp;

bool _hasEndpointDeclaration(ManagedProviderEndpointConfig endpoint) =>
    endpoint.url.isNotEmpty ||
    endpoint.method.toUpperCase() != 'GET' ||
    endpoint.responsePath != null && endpoint.responsePath!.isNotEmpty ||
    endpoint.body.isNotEmpty ||
    endpoint.headers.isNotEmpty ||
    endpoint.windows.isNotEmpty ||
    (endpoint.credentialTemplate != null &&
        endpoint.credentialTemplate!.isNotEmpty);

String? _defaultText(String? value) =>
    value == null || value.isEmpty ? null : value;

String? _defaultJson(Map<String, Object?> value) =>
    value.isEmpty ? null : jsonEncode(value);
