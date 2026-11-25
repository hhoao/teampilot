/// Identifies one immutable home-plane revision.
final class EnvironmentRevision {
  const EnvironmentRevision({required this.planeId, required this.revision});

  final String planeId;
  final int revision;

  @override
  bool operator ==(Object other) =>
      other is EnvironmentRevision &&
      other.planeId == planeId &&
      other.revision == revision;

  @override
  int get hashCode => Object.hash(planeId, revision);
}
