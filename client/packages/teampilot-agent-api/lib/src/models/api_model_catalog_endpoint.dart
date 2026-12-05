/// Supported provider API model-list response formats.
enum ApiModelCatalogProtocol { openAi, anthropic }

/// Canonical `/models` URI for a provider base URL.
///
/// An empty [baseUrl] falls back to the protocol's official endpoint. A base
/// URL that already ends in `/models` is kept; otherwise `/v1/models` is
/// appended (or `/models` after a `/v1` path).
Uri apiModelCatalogModelsUri(
  String baseUrl,
  ApiModelCatalogProtocol protocol,
) {
  final trimmed = baseUrl.trim();
  if (trimmed.isEmpty) {
    return Uri.parse(
      protocol == ApiModelCatalogProtocol.openAi
          ? 'https://api.openai.com/v1/models'
          : 'https://api.anthropic.com/v1/models',
    );
  }

  final parsed = Uri.parse(trimmed);
  final path = parsed.path.replaceFirst(RegExp(r'/+$'), '');
  if (path.endsWith('/models')) return parsed;
  final suffix = path.endsWith('/v1') ? '/models' : '/v1/models';
  return parsed.replace(path: '${path.isEmpty ? '' : path}$suffix');
}

/// Identity of the catalog behind [baseUrl].
///
/// Providers that resolve to the same URI share one cache entry, one in-flight
/// fetch, and one refresh.
String apiModelCatalogSourceKey(
  String baseUrl,
  ApiModelCatalogProtocol protocol,
) {
  final uri = apiModelCatalogModelsUri(baseUrl, protocol).toString();
  return 'api:${uri.replaceFirst(RegExp(r'/+$'), '')}';
}
