import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/cli_update_plane.dart';

void main() {
  test('local work maps to the local target id', () {
    expect(
      cliUpdatePlaneIdFor(
        isRemote: false,
        isTermux: false,
        sshProfileId: null,
      ),
      'local',
    );
  });

  test('termux work maps to the termux default id', () {
    expect(
      cliUpdatePlaneIdFor(
        isRemote: true,
        isTermux: true,
        sshProfileId: null,
      ),
      'termux:default',
    );
  });

  test('ssh work maps to the profile id', () {
    expect(
      cliUpdatePlaneIdFor(
        isRemote: true,
        isTermux: false,
        sshProfileId: 'p1',
      ),
      'ssh:p1',
    );
  });

  test('ssh work without a profile is unbound', () {
    expect(
      cliUpdatePlaneIdFor(
        isRemote: true,
        isTermux: false,
        sshProfileId: null,
      ),
      'remote:unbound',
    );
    expect(
      cliUpdatePlaneIdFor(
        isRemote: true,
        isTermux: false,
        sshProfileId: '   ',
      ),
      'remote:unbound',
    );
  });
}
