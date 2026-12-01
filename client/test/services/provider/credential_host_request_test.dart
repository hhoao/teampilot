import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/provider/credential_host_request.dart';
import 'package:teampilot/services/storage/runtime_context.dart';
import '../../support/in_memory_filesystem.dart';

void main() {
  group('CredentialHostRequest', () {
    test('bare path is unchanged', () {
      const preferencePath = '/usr/bin/claude';

      expect(
        CredentialHostRequest.hostExecutable(
          preferencePath,
          storage: fakeHomeStorage(),
        ),
        '/usr/bin/claude',
      );
      expect(
        CredentialHostRequest.hostArguments(preferencePath, const [
          'auth',
          'login',
        ], storage: fakeHomeStorage()),
        ['auth', 'login'],
      );
      expect(
        CredentialHostRequest.cliPathDialect(
          preferencePath,
          storage: fakeHomeStorage(),
        ),
        Platform.isWindows ? PathDialect.windows : PathDialect.posix,
      );
    });

    test('wsl.exe wrapper on native context keeps wsl.exe', () {
      const preferencePath = 'wsl.exe -d Ubuntu /usr/bin/claude';
      const subcommand = ['auth', 'login'];

      expect(
        CredentialHostRequest.hostExecutable(
          preferencePath,
          modeOverride: StorageBackendMode.native,
          storage: fakeHomeStorage(),
        ),
        'wsl.exe',
      );
      expect(
        CredentialHostRequest.hostArguments(
          preferencePath,
          subcommand,
          modeOverride: StorageBackendMode.native,
          storage: fakeHomeStorage(),
        ),
        ['-d', 'Ubuntu', '/usr/bin/claude', ...subcommand],
      );
      expect(
        CredentialHostRequest.cliPathDialect(
          preferencePath,
          modeOverride: StorageBackendMode.native,
          storage: fakeHomeStorage(),
        ),
        PathDialect.wsl,
      );
    }, skip: Platform.isWindows ? false : 'wsl.exe paths are Windows-only');

    test('wsl.exe wrapper on wsl context unwraps to linux path', () {
      const preferencePath = 'wsl.exe -d Ubuntu /usr/bin/claude';
      const subcommand = ['auth', 'login'];

      expect(
        CredentialHostRequest.hostExecutable(
          preferencePath,
          modeOverride: StorageBackendMode.wsl,
          storage: fakeHomeStorage(),
        ),
        '/usr/bin/claude',
      );
      expect(
        CredentialHostRequest.hostArguments(
          preferencePath,
          subcommand,
          modeOverride: StorageBackendMode.wsl,
          storage: fakeHomeStorage(),
        ),
        subcommand,
      );
      expect(
        CredentialHostRequest.cliPathDialect(
          preferencePath,
          modeOverride: StorageBackendMode.wsl,
          storage: fakeHomeStorage(),
        ),
        PathDialect.wsl,
      );
    }, skip: Platform.isWindows ? false : 'wsl.exe paths are Windows-only');
  });
}
