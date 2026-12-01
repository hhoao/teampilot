import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('windows keys cover the Git Bash spelling', () {
    final keys = agentWorkspaceMetadataKeys(
      r'C:\Users\haung\repo',
      usesPosixPaths: false,
    ).toSet();

    expect(keys, contains(r'C:\Users\haung\repo'));
    expect(keys, contains('C:/Users/haung/repo'));
    expect(
      keys,
      contains('/c/Users/haung/repo'),
      reason: 'a CLI running under Git Bash keys trust by the /c/ spelling',
    );
    expect(
      keys,
      contains('/mnt/c/Users/haung/repo'),
      reason: 'the same directory inside WSL uses /mnt/c',
    );
  }, skip: Platform.isWindows ? false : 'Windows path keys are Windows-only');

  test('msys workspace paths map back to the windows keys', () {
    final fromMsys = agentWorkspaceMetadataKeys(
      '/c/Users/haung/repo',
      usesPosixPaths: true,
    ).toSet();
    final fromWindows = agentWorkspaceMetadataKeys(
      r'C:\Users\haung\repo',
      usesPosixPaths: false,
    ).toSet();

    expect(fromMsys, contains(r'C:\Users\haung\repo'));
    expect(fromMsys, containsAll(fromWindows));
  }, skip: Platform.isWindows ? false : 'Windows path keys are Windows-only');
}
