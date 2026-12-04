import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/hook/hook_event_capability.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../../../support/in_memory_filesystem.dart';

void main() {
  setUp(() => AgentCatalog.instance.configureForTestWithNoopPorts());
  final provider = AppProviderConfig(
    id: 'codebuddy',
    cli: AgentId('codebuddy'),
    name: 'CodeBuddy',
    isOfficial: true,
  );

  test('skills use the Claude-family skills/ layout and / invocation', () {
    final registry = AgentCatalog.instance;
    final skill = registry.capability<SkillCapability>(
      const AgentId('codebuddy'),
    );
    expect(skill, isA<DefaultSkillCapability>());
    expect(skill!.skillsSubdir, 'skills');
    expect(skill.skillInvocationPrefix, '/');
  });

  test('shared matrix exposes codebuddy support', () {
    expect(
      HookEventCapability.nativeEvent(
        HookEvent.preToolUse,
        AgentId('codebuddy'),
        registry: AgentCatalog.instance,
      ),
      'PreToolUse',
    );
    expect(
      HookEventCapability.nativeEvent(
        HookEvent.sessionStart,
        AgentId('codebuddy'),
        registry: AgentCatalog.instance,
      ),
      'SessionStart',
    );
  });

  test('records the sign-in token and probes ready afterwards', () async {
    final fs = InMemoryFilesystem();
    final storage = fakeHomeStorage(filesystem: fs, appDataRoot: '/tp');
    final cap = CodebuddyProviderCapability(storage: storage);
    // The CLI keeps its login under the platform's application-support root
    // (Linux `.local/share`, macOS `Library/Application Support`, Windows
    // `AppData/Local`), so derive the directory from the store rather than
    // hard-coding one platform's layout.
    final store = CodebuddyAuthStore(
      fs: fs,
      basePath: storage.paths.basePath,
      pathContext: fs.pathContext,
    );
    final authDir = store.authDirIn(store.loginHome(provider.id));
    await fs.ensureDir(authDir);
    await fs.atomicWrite(
      '$authDir/Tencent-Cloud.coding-copilot.info',
      jsonEncode({
        'auth': {
          'accessToken': 'tok-1',
          'expiresAt': DateTime.now()
              .add(const Duration(days: 10))
              .millisecondsSinceEpoch,
        },
        'account': {'nickname': 'tester'},
      }),
    );

    expect((await cap.probe(provider)).isReady, isFalse);
    final result = await cap.execute(
      providerId: provider.id,
      kind: ProviderCredentialActionKind.login,
    );
    expect(result.ok, isTrue);
    expect(
      (await fs.stat('/tp/providers/codebuddy/codebuddy.auth.json')).isFile,
      isTrue,
    );
    expect((await cap.probe(provider)).isReady, isTrue);
  });

  test('an expired token does not probe ready', () async {
    final fs = InMemoryFilesystem();
    final storage = fakeHomeStorage(filesystem: fs, appDataRoot: '/tp');
    final cap = CodebuddyProviderCapability(storage: storage);
    await fs.ensureDir('/tp/providers/codebuddy');
    await fs.atomicWrite(
      '/tp/providers/codebuddy/codebuddy.auth.json',
      jsonEncode({
        'accessToken': 'tok-expired',
        'expiresAt': DateTime.now()
            .subtract(const Duration(days: 1))
            .millisecondsSinceEpoch,
      }),
    );
    expect((await cap.probe(provider)).isReady, isFalse);
  });

  test('login without any captured auth fails verification', () async {
    final storage = fakeHomeStorage();
    final cap = CodebuddyProviderCapability(storage: storage);
    final result = await cap.execute(
      providerId: provider.id,
      kind: ProviderCredentialActionKind.login,
    );
    expect(result.ok, isFalse);
    expect(result.failure?.code, CredentialActionFailureCode.verifyFailed);
  });

  test('non-login actions are unsupported', () async {
    final storage = fakeHomeStorage();
    final cap = CodebuddyProviderCapability(storage: storage);
    final result = await cap.execute(
      providerId: provider.id,
      kind: ProviderCredentialActionKind.revoke,
    );
    expect(result.ok, isFalse);
    expect(result.failure?.code, CredentialActionFailureCode.unsupported);
  });
}
