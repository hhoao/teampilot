import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

/// Distinguishes an implemented capability from an unsupported operation or an
/// implementation whose required configuration is absent.
enum CapabilityAvailability { available, unsupported, missingConfiguration }

/// Opaque credential identity. Secret material is deliberately not part of a
/// reference and must only cross the lease boundary.
final class CredentialReference extends Equatable {
  const CredentialReference({required this.id, required this.kind})
    : assert(id != ''),
      assert(kind != '');

  final String id;
  final String kind;

  @override
  List<Object?> get props => [id, kind];
}

enum CredentialHealth { ready, expiring, rejected, missing }

/// Non-secret result of checking whether a credential reference can be used.
final class CredentialProbe extends Equatable {
  const CredentialProbe({
    required this.health,
    this.availability = CapabilityAvailability.available,
    this.expiresAt,
    this.message,
  });

  final CredentialHealth health;
  final CapabilityAvailability availability;
  final DateTime? expiresAt;
  final String? message;

  @override
  List<Object?> get props => [health, availability, expiresAt, message];
}

enum CredentialActionKind {
  login,
  importFromGlobal,
  importFromFile,
  importFromDirectory,
  revoke,
}

/// Declarative credential action exposed to a host UI.
final class CredentialAction extends Equatable {
  const CredentialAction({
    required this.kind,
    required this.label,
    this.primary = false,
    this.showWhenReady = true,
  });

  final CredentialActionKind kind;
  final String label;
  final bool primary;
  final bool showWhenReady;

  @override
  List<Object?> get props => [kind, label, primary, showWhenReady];
}

/// A non-secret interactive challenge returned by an authentication flow.
final class AuthChallenge extends Equatable {
  const AuthChallenge({
    required this.kind,
    required this.instructions,
    this.verificationUri,
    this.userCode,
    this.expiresAt,
  }) : assert(kind.length > 0);

  final String kind;
  final String instructions;
  final Uri? verificationUri;
  final String? userCode;
  final DateTime? expiresAt;

  @override
  List<Object?> get props => [
    kind,
    instructions,
    verificationUri,
    userCode,
    expiresAt,
  ];
}

/// Starts or completes authentication without putting secret values in a
/// provider descriptor or catalog snapshot.
final class AuthRequest extends Equatable {
  AuthRequest({
    required this.reference,
    Iterable<String> scopes = const [],
    this.challenge,
    this.authorizationCode,
  }) : scopes = List.unmodifiable(scopes);

  final CredentialReference reference;
  final List<String> scopes;
  final AuthChallenge? challenge;
  final String? authorizationCode;

  @override
  List<Object?> get props => [reference, scopes, challenge, authorizationCode];

  @override
  String toString() =>
      'AuthRequest(reference: $reference, scopes: $scopes, '
      'challenge: $challenge, authorizationCode: <redacted>)';
}

/// Control-plane request to refresh the secret behind a reference.
final class AuthRefreshRequest extends Equatable {
  AuthRefreshRequest({
    required this.reference,
    Iterable<String> scopes = const [],
    this.minimumEpoch = 0,
    this.forceRefresh = false,
  }) : scopes = List.unmodifiable(scopes);

  final CredentialReference reference;
  final List<String> scopes;
  final int minimumEpoch;
  final bool forceRefresh;

  @override
  List<Object?> get props => [reference, scopes, minimumEpoch, forceRefresh];
}

/// Authentication either produces a challenge, a lease, or an explicit
/// unavailable result. It never carries a refresh token.
final class AuthResult {
  const AuthResult._({
    this.lease,
    this.challenge,
    required this.availability,
    this.health,
    this.message,
  });

  const AuthResult.success(CredentialLease lease)
    : this._(
        lease: lease,
        availability: CapabilityAvailability.available,
        health: CredentialHealth.ready,
      );

  const AuthResult.challenge(AuthChallenge challenge)
    : this._(
        challenge: challenge,
        availability: CapabilityAvailability.available,
      );

  const AuthResult.unavailable({
    required CredentialHealth health,
    CapabilityAvailability availability = CapabilityAvailability.available,
    String? message,
  }) : this._(health: health, availability: availability, message: message);

  final CredentialLease? lease;
  final AuthChallenge? challenge;
  final CapabilityAvailability availability;
  final CredentialHealth? health;
  final String? message;
}

/// Credential discovery and UI actions for one opaque reference.
abstract interface class CredentialCapability implements AgentCapability {
  Future<CredentialProbe> probe(CredentialReference reference);

  List<CredentialAction> actionsFor(CredentialReference reference);
}

/// Control-plane authentication boundary. Implementations retain refresh
/// tokens; work-plane consumers only receive [CredentialLease] values.
abstract interface class AuthFlow implements AgentCapability {
  Future<AuthResult> authenticate(AuthRequest request);

  Future<AuthResult> refresh(AuthRefreshRequest request);
}

/// Request for a short-lived credential bound to one work-plane session.
final class CredentialLeaseRequest extends Equatable {
  CredentialLeaseRequest({
    required this.reference,
    required this.sessionId,
    Iterable<String> scopes = const [],
    this.minimumEpoch = 0,
    this.forceRefresh = false,
  }) : assert(sessionId != ''),
       scopes = List.unmodifiable(scopes);

  final CredentialReference reference;
  final String sessionId;
  final List<String> scopes;
  final int minimumEpoch;
  final bool forceRefresh;

  @override
  List<Object?> get props => [
    reference,
    sessionId,
    scopes,
    minimumEpoch,
    forceRefresh,
  ];
}

/// Short-lived work-plane credential. This type intentionally has no Equatable
/// or JSON API so token material is not accidentally persisted or compared.
final class CredentialLease {
  CredentialLease({
    required this.accessToken,
    required this.expiresAt,
    required this.epoch,
    Iterable<String> scopes = const [],
  }) : assert(epoch >= 0),
       scopes = List.unmodifiable(scopes);

  final String accessToken;
  final DateTime expiresAt;
  final int epoch;
  final List<String> scopes;

  bool isUsable(DateTime now) =>
      accessToken.isNotEmpty && expiresAt.isAfter(now);

  @override
  String toString() =>
      'CredentialLease(accessToken: <redacted>, expiresAt: $expiresAt, '
      'epoch: $epoch, scopes: $scopes)';
}

/// Indicates that no usable lease can currently be minted.
final class CredentialUnavailableException implements Exception {
  const CredentialUnavailableException(this.health);

  final CredentialHealth health;

  @override
  String toString() => 'CredentialUnavailableException($health)';
}

/// Mints or reuses a lease without exposing control-plane refresh tokens.
abstract interface class CredentialLeaseProvider implements AgentCapability {
  Future<CredentialLease> lease(CredentialLeaseRequest request);
}
