/// Identifies one immutable home-plane revision and its storage root.
final class EnvironmentRevision {
  const EnvironmentRevision({
    required this.planeId,
    required this.revision,
    required this.rootIdentity,
  }) : assert(revision >= 0);

  final String planeId;
  final int revision;
  final String rootIdentity;

  @override
  bool operator ==(Object other) =>
      other is EnvironmentRevision &&
      other.planeId == planeId &&
      other.revision == revision &&
      other.rootIdentity == rootIdentity;

  @override
  int get hashCode => Object.hash(planeId, revision, rootIdentity);
}
