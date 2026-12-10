import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show AgentWritableFileSystem;

import 'managed_provider.dart';
import 'provider_usage_snapshot.dart';

/// A request-scoped view of the credential values one query may read.
///
/// Values are available only through this explicit scope; its diagnostic
/// representation never includes field values.
abstract interface class ProviderCredentialScope {
  bool get isEmpty;
  Iterable<String> get fields;
  String? valueFor(String field);
}

class ManagedProviderCredentialScope implements ProviderCredentialScope {
  ManagedProviderCredentialScope(Map<String, String> values)
    : _values = Map.unmodifiable(values);

  final Map<String, String> _values;

  @override
  bool get isEmpty => _values.isEmpty;

  @override
  Iterable<String> get fields => _values.keys;

  @override
  String? valueFor(String field) => _values[field];

  @override
  String toString() => 'ManagedProviderCredentialScope(<redacted>)';
}

/// Resolves the credentials one managed-provider entry needs.
///
/// The host implements this; an agent package only consumes it. A `null` or
/// empty result means the entry is not configured yet.
abstract interface class ProviderCredentialResolver {
  Future<ProviderCredentialScope?> resolve(ManagedProvider provider);
}

/// The transport request passed to a managed-provider HTTP client.
///
/// The query supplies request metadata; the injected client owns the actual
/// network request and platform-specific HTTP implementation.
class ProviderUsageHttpRequest {
  ProviderUsageHttpRequest({
    required this.method,
    required this.uri,
    Map<String, String> headers = const {},
    this.body,
  }) : headers = Map.unmodifiable(headers);

  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final String? body;
}

class ProviderUsageHttpResponse {
  const ProviderUsageHttpResponse({
    required this.statusCode,
    required this.body,
    this.headers = const {},
  });

  final int statusCode;
  final String body;
  final Map<String, String> headers;
}

/// Injectable transport boundary for managed-provider usage requests.
abstract interface class ProviderUsageHttpClient {
  Future<ProviderUsageHttpResponse> send(ProviderUsageHttpRequest request);
}

/// Everything a query engine may touch while fetching one entry's usage.
///
/// Queries are pure w.r.t. the host: they read login files through [fs] under
/// [basePath], resolve stored secrets through [credentials], and perform the
/// HTTP call through [http]. [now] is injected so snapshots stay deterministic
/// in tests.
class ManagedProviderQueryContext {
  const ManagedProviderQueryContext({
    required this.fs,
    required this.basePath,
    required this.credentials,
    required this.http,
    required this.now,
  });

  /// Filesystem the query reads CLI login files through.
  final AgentWritableFileSystem fs;

  /// Root the entry's credential files are resolved under (its CLI HOME).
  final String basePath;

  /// Host resolver for this entry's stored or linked credentials.
  final ProviderCredentialResolver credentials;

  final ProviderUsageHttpClient http;

  final DateTime now;
}

/// One query engine contributed by an agent package.
///
/// A [ManagedProvider.queryId] selects the engine; several presets may share
/// one engine (for example the declarative `http-json` mapping).
abstract interface class ManagedProviderUsageQuery {
  /// Stable id matched against [ManagedProvider.queryId].
  String get id;

  Future<ProviderUsageSnapshot> fetch(
    ManagedProvider provider,
    ManagedProviderQueryContext context,
  );
}

enum ManagedProviderUsageQueryErrorCode {
  missingCredential,
  authenticationFailed,
  networkFailed,
  httpFailed,
  responseParseFailed,
  unsupported,
}

/// Secret-free, typed failures from a usage query.
class ManagedProviderUsageQueryError implements Exception {
  const ManagedProviderUsageQueryError(this.code);

  final ManagedProviderUsageQueryErrorCode code;

  String get message => 'Managed provider usage query ${code.name}.';

  @override
  String toString() => 'ManagedProviderUsageQueryError: $message';
}
