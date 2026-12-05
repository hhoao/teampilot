import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  test('revision identity includes the immutable storage root', () {
    const first = EnvironmentRevision(
      planeId: 'home',
      revision: 1,
      rootIdentity: '/first',
    );
    const same = EnvironmentRevision(
      planeId: 'home',
      revision: 1,
      rootIdentity: '/first',
    );
    const otherRoot = EnvironmentRevision(
      planeId: 'home',
      revision: 1,
      rootIdentity: '/second',
    );

    expect(first, same);
    expect(first.hashCode, same.hashCode);
    expect(first, isNot(otherRoot));
  });
}
