import 'dart:convert';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/host/app_host_environment.dart';

import '../../../../support/post_frame_test_harness.dart';

void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  late CursorHeadlessCapability cap;
  const loggedInAuthJson = '{"accessToken":"at1","refreshToken":"rt1"}';

  late CursorHomeLayout layout;
  late String configDir;

  setUp(() {
    cap = CursorHeadlessCapability(
      storage: testHomeStorage,
      environment: buildAppHostEnvironment(
        registry: AgentCatalog.instance,
        linkedCredentialLookup: null,
        storage: testHomeStorage,
        sessionCapability: (id) =>
            AgentCatalog.instance.capability<CliSessionCapability>(id) ??
            const DefaultCliConfigLayout(),
      ),
    );
    layout = CursorHomeLayout(pathContext: testHomeStorage.fs.pathContext);
    configDir = p.join(testHomeStorage.home, 'headless-home');
  });

  HeadlessLaunchContext ctx({
    String providerId = 'work',
    AppProviderConfig? provider,
  }) => HeadlessLaunchContext(
    provider: provider,
    providerId: providerId,
    model: '',
    effort: '',
    configDir: configDir,
  );

  /// Seeds a logged-in official provider store under the test home storage.
  Future<void> seedProviderStore(String providerId) async {
    final fs = testHomeStorage.fs;
    final serviceHome = p.join(
      testHomeStorage.paths.basePath,
      'providers',
      'cursor',
      providerId,
      'home',
    );
    await fs.writeString(
      layout.cliConfig(serviceHome),
      '{"authInfo":{"userId":"u1","authId":"a1"}}',
    );
    await fs.ensureDir(layout.authDir(serviceHome));
    await fs.writeString(layout.authJson(serviceHome), loggedInAuthJson);
  }

  test(
    'provision materializes provider credentials into the isolated home',
    () async {
      await seedProviderStore('work');
      const provider = AppProviderConfig(
        id: 'work',
        cli: AgentId('cursor'),
        name: 'Work',
        isOfficial: true,
      );

      final result = await cap.provision(ctx(provider: provider));

      expect(result.status, HeadlessProvisionStatus.ready);
      expect(result.warnings, isEmpty);
      // Auth landed at the platform anchor inside the temp home, and the
      // cli-config came along for the ride (cursor-agent needs both).
      expect(
        await testHomeStorage.fs.readString(layout.authJson(configDir)),
        loggedInAuthJson,
      );
      expect(
        (await testHomeStorage.fs.stat(layout.cliConfig(configDir))).isFile,
        isTrue,
      );
    },
  );

  test(
    'provision reports credentialsMissing when official provider has no login',
    () async {
      const provider = AppProviderConfig(
        id: 'work',
        cli: AgentId('cursor'),
        name: 'Work',
        isOfficial: true,
      );

      final result = await cap.provision(ctx(provider: provider));

      expect(result.status, HeadlessProvisionStatus.credentialsMissing);
      expect(result.warnings, isEmpty);
    },
  );

  test(
    'provision is ready for non-official providers without credentials',
    () async {
      const provider = AppProviderConfig(
        id: 'custom',
        cli: AgentId('cursor'),
        name: 'Custom',
      );

      final result = await cap.provision(
        ctx(provider: provider, providerId: 'custom'),
      );

      expect(result.status, HeadlessProvisionStatus.ready);
    },
  );

  test(
    'provision falls back to the global login under the storage home',
    () async {
      final fs = testHomeStorage.fs;
      await fs.ensureDir(layout.authDir(testHomeStorage.home));
      await fs.writeString(
        layout.authJson(testHomeStorage.home),
        loggedInAuthJson,
      );

      final result = await cap.provision(ctx(providerId: ''));

      expect(result.status, HeadlessProvisionStatus.ready);
      final auth = await fs.readString(layout.authJson(configDir));
      expect(jsonDecode(auth!)['accessToken'], 'at1');
    },
  );

  test('provision reports credentialsMissing without a login', () async {
    final result = await cap.provision(ctx(providerId: ''));

    expect(result.status, HeadlessProvisionStatus.credentialsMissing);
    expect(result.warnings, isEmpty);
  });

  test('buildEnvironment pins every anchor inside the temp home', () {
    final env = cap.buildEnvironment(
      HeadlessLaunchContext(
        prompt: 'P',
        model: '',
        effort: '',
        configDir: '/tmp/headless-home',
      ),
    );
    expect(env['HOME'], '/tmp/headless-home');
    expect(env['USERPROFILE'], '/tmp/headless-home');
    expect(
      env['CURSOR_CONFIG_DIR'],
      p.join('/tmp/headless-home', CursorHomeLayout.cursorDirName),
    );
    // POSIX-style temp dir → XDG branch on any host (deterministic).
    expect(env['XDG_CONFIG_HOME'], '/tmp/headless-home/.config');
    expect(env.containsKey('APPDATA'), isFalse);
  });
}
