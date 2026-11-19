import 'package:flutter/foundation.dart';

/// Props for CLI-specific form sections rendered below common fields.
@immutable
class ProviderFormSectionProps {
  const ProviderFormSectionProps({
    required this.config,
    required this.apiKeyField,
    required this.baseUrl,
    required this.defaultModel,
    required this.extra,
    required this.onExtraChanged,
    required this.onApiKeyFieldChanged,
  });

  final Map<String, Object?> config;
  final String apiKeyField;
  final String baseUrl;
  final String defaultModel;
  final Map<String, Object?> extra;
  final ValueChanged<Map<String, Object?>> onExtraChanged;
  final ValueChanged<String> onApiKeyFieldChanged;
}

/// Values collected from the provider form shell before [buildConfig].
@immutable
class ProviderFormInput {
  const ProviderFormInput({
    required this.baseUrl,
    required this.defaultModel,
    required this.apiKeyField,
    required this.config,
    this.extra = const {},
  });

  final String baseUrl;
  final String defaultModel;
  final String apiKeyField;
  final Map<String, Object?> config;
  final Map<String, Object?> extra;
}
