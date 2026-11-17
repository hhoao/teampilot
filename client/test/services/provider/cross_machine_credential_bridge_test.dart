import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/models/app_provider_config.dart';
import 'package:teampilot/models/runtime_target.dart';
import 'package:teampilot/services/chat/launch/staging/manifest/work_plane_paths.dart';
import 'package:teampilot/services/cli/claude/provider/claude_provider_credentials_service.dart';
import 'package:teampilot/services/cli/codex/provider/codex_auth_artifacts.dart';
import 'package:teampilot/services/cli/codex/provider/codex_provider_credentials_service.dart';
import 'package:teampilot/services/chat/launch/config_profile_service.dart';
import 'package:teampilot/services/provider/control_plane_profile_paths.dart';
import 'package:teampilot/services/provider/credential_binding.dart';
import 'package:teampilot/services/provider/cross_machine_credential_bridge.dart';
import 'package:teampilot/services/cli/cursor/provider/cursor_home_layout.dart';
import 'package:teampilot/services/cli/cursor/provider/cursor_provider_credentials_service.dart';
import 'package:teampilot/services/cli/opencode/provider/opencode_data_layout.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage/runtime_context.dart';
import 'package:teampilot/services/storage/runtime_layout.dart';

import '../../support/in_memory_filesystem.dart';

RuntimeContext _memoryContext(String dir, InMemoryFilesystem fs) =>
    RuntimeContext(
      target: RuntimeTarget.local(),
      filesystem: fs,
      home: dir,
      cwd: dir,
      appDataRoot: dir,
      paths: AppPaths(dir),
    );

void main() {
  test(
    'materializeClaudeCredential copies home credential to work plane',
    () async {
      final homeFs = InMemoryFilesystem();
      final workFs = InMemoryFilesystem();
      final catalog = ControlPlaneProfilePaths(
        _memoryContext('/home-catalog', homeFs),
      );
      final work = ConfigProfileService(
        basePath: '/work',
        home: '/work-home',
        fs: workFs,
        storage: HomeStorage(_memoryContext('/work', workFs)),
        layout: _memoryContext('/work', workFs).layout,
      );

      final svc = ClaudeProviderCredentialsService(
        fs: catalog.fs,
        basePath: catalog.basePath,
        storage: HomeStorage(_memoryContext('/home-catalog', homeFs)),
        resolveHomeDirectory: () => catalog.home,
      );
      final src = svc.credentialPath('anthropic');
      await catalog.fs.ensureDir(svc.providerDir('anthropic'));
      await catalog.fs.writeString(src, '{"token":"home-secret"}');
      expect(await catalog.fs.readBytes(src), isNotEmpty);

      final copied =
          await CrossMachineCredentialBridge.materializeClaudeCredential(
            storage: HomeStorage(_memoryContext('/home-catalog', homeFs)),
            catalog: catalog,
            work: work,
            providerId: 'anthropic',
            binding: CredentialBindingKind.isolated,
          );
      expect(copied, isTrue);

      final workSvc = ClaudeProviderCredentialsService(
        storage: HomeStorage(_memoryContext('/work', workFs)),
        fs: work.fs,
        basePath: work.basePath,
        resolveHomeDirectory: () => work.home,
      );
      final destBytes = await work.fs.readBytes(
        workSvc.credentialPath('anthropic'),
      );
      expect(destBytes, isNotNull);
      expect(String.fromCharCodes(destBytes!), contains('home-secret'));
    },
  );

  test(
    'materializeClaudeCredential returns false when source missing',
    () async {
      final catalog = ControlPlaneProfilePaths(
        _memoryContext('/home-catalog', InMemoryFilesystem()),
      );
      final work = ConfigProfileService(
        basePath: '/work',
        home: '/work-home',
        fs: InMemoryFilesystem(),
        storage: HomeStorage(_memoryContext('/work', InMemoryFilesystem())),
        layout: _memoryContext('/work', InMemoryFilesystem()).layout,
      );

      expect(
        await CrossMachineCredentialBridge.materializeClaudeCredential(
          storage: HomeStorage(
            _memoryContext('/home-catalog', InMemoryFilesystem()),
          ),
          catalog: catalog,
          work: work,
          providerId: 'missing',
          binding: CredentialBindingKind.linked,
        ),
        isFalse,
      );
    },
  );

  test('materializeCodexAuth copies auth.json to work plane', () async {
    final homeFs = InMemoryFilesystem();
    final workFs = InMemoryFilesystem();
    final catalog = ControlPlaneProfilePaths(
      _memoryContext('/home-catalog', homeFs),
    );
    final work = ConfigProfileService(
      basePath: '/work',
      home: '/work-home',
      fs: workFs,
      storage: HomeStorage(_memoryContext('/work', workFs)),
      layout: _memoryContext('/work', workFs).layout,
    );

    final catalogSvc = CodexProviderCredentialsService(
      storage: HomeStorage(_memoryContext('/home-catalog', homeFs)),
      fs: catalog.fs,
      basePath: catalog.basePath,
    );
    final src = catalogSvc.credentialPath('openai');
    await catalog.fs.ensureDir(catalogSvc.providerDir('openai'));
    await catalog.fs.writeString(src, '{"access_token":"x"}');

    expect(
      await CrossMachineCredentialBridge.materializeCodexAuth(
        storage: HomeStorage(_memoryContext('/home-catalog', homeFs)),
        catalog: catalog,
        work: work,
        providerId: 'openai',
      ),
      isTrue,
    );

    final dest = work.pathContext.join(
      work.basePath,
      'providers',
      const AgentId('codex').value,
      'openai',
      CodexAuthArtifacts.authFileName,
    );
    expect(
      String.fromCharCodes((await work.fs.readBytes(dest))!),
      contains('access_token'),
    );
  });

  test(
    'materializeCursorCredential copies auth.json to work home tree',
    () async {
      final homeFs = InMemoryFilesystem();
      final workFs = InMemoryFilesystem();
      final catalog = ControlPlaneProfilePaths(
        _memoryContext('/home-catalog', homeFs),
      );
      final work = ConfigProfileService(
        basePath: '/work',
        home: '/work-home',
        fs: workFs,
        storage: HomeStorage(_memoryContext('/work', workFs)),
        layout: _memoryContext('/work', workFs).layout,
      );

      final catalogSvc = CursorProviderCredentialsService(
        storage: HomeStorage(_memoryContext('/home-catalog', homeFs)),
        fs: catalog.fs,
        basePath: catalog.basePath,
      );
      final authPath = CursorHomeLayout(
        pathContext: catalog.fs.pathContext,
      ).authJson(catalogSvc.providerHome('default'));
      await catalog.fs.ensureDir(catalog.fs.pathContext.dirname(authPath));
      await catalog.fs.writeString(authPath, '{"accessToken":"remote-token"}');
      await catalog.fs.writeString(
        CursorHomeLayout(
          pathContext: catalog.fs.pathContext,
        ).cliConfig(catalogSvc.providerHome('default')),
        '{"authInfo":{"userId":"u1"}}',
      );

      expect(
        await CrossMachineCredentialBridge.materializeCursorCredential(
          storage: HomeStorage(_memoryContext('/home-catalog', homeFs)),
          catalog: catalog,
          work: work,
          providerId: 'default',
        ),
        isTrue,
      );

      final workSvc = CursorProviderCredentialsService(
        storage: HomeStorage(_memoryContext('/work', workFs)),
        fs: work.fs,
        basePath: work.basePath,
      );
      // The bridge pins the work plane to the linux anchor (SSH remotes are
      // always POSIX) — match that when locating the copied auth.json.
      final dest = CursorHomeLayout(
        pathContext: work.fs.pathContext,
        platform: CursorHomePlatform.linux,
      ).authJson(workSvc.providerHome('default'));
      expect(
        String.fromCharCodes((await work.fs.readBytes(dest))!),
        contains('remote-token'),
      );
      expect(
        String.fromCharCodes(
          (await work.fs.readBytes(
            CursorHomeLayout(
              pathContext: work.fs.pathContext,
            ).cliConfig(workSvc.providerHome('default')),
          ))!,
        ),
        contains('userId'),
      );
    },
  );

  test(
    'materializeOpencodeAuth writes synthesized auth.json to work plane',
    () async {
      const layout = OpencodeDataLayout();
      final workFs = InMemoryFilesystem();
      final work = ConfigProfileService(
        basePath: '/work',
        home: '/work-home',
        fs: workFs,
        storage: HomeStorage(_memoryContext('/work', workFs)),
        layout: _memoryContext('/work', workFs).layout,
      );

      const provider = AppProviderConfig(
        id: 'official',
        cli: AgentId('opencode'),
        name: 'Official',
        apiKey: 'sk-cross',
        config: {'credentialKind': 'apiKey'},
      );

      expect(
        await CrossMachineCredentialBridge.materializeOpencodeAuth(
          catalog: ControlPlaneProfilePaths(
            _memoryContext('/home-catalog', InMemoryFilesystem()),
          ),
          work: work,
          provider: provider,
        ),
        isTrue,
      );

      final providerDir = work.fs.pathContext.join(
        work.basePath,
        'providers',
        const AgentId('opencode').value,
        'official',
      );
      final dest = layout.providerAuthJsonPath(providerDir);
      expect(
        String.fromCharCodes((await work.fs.readBytes(dest))!),
        contains('sk-cross'),
      );
    },
  );

  test(
    'materializeCodexAuth uses POSIX dest when work base is remote',
    () async {
      final homeFs = InMemoryFilesystem();
      final workFs = InMemoryFilesystem(
        pathContext: p.Context(style: p.Style.windows),
      );
      const workRoot = '/root/.local/share/com.hhoa.teampilot';
      final catalog = ControlPlaneProfilePaths(
        _memoryContext('/home-catalog', homeFs),
      );
      final work = ConfigProfileService(
        basePath: workRoot,
        home: '/work-home',
        fs: workFs,
        storage: HomeStorage(_memoryContext(workRoot, workFs)),
        layout: _memoryContext(workRoot, workFs).layout,
      );

      final catalogSvc = CodexProviderCredentialsService(
        storage: HomeStorage(_memoryContext('/home-catalog', homeFs)),
        fs: catalog.fs,
        basePath: catalog.basePath,
      );
      final src = catalogSvc.credentialPath('openai');
      await catalog.fs.ensureDir(catalogSvc.providerDir('openai'));
      await catalog.fs.writeString(src, '{"access_token":"x"}');

      expect(
        await CrossMachineCredentialBridge.materializeCodexAuth(
          storage: HomeStorage(_memoryContext('/home-catalog', homeFs)),
          catalog: catalog,
          work: work,
          providerId: 'openai',
        ),
        isTrue,
      );

      final dest = work.joinWork(
        work.basePath,
        'providers',
        const AgentId('codex').value,
        'openai',
        CodexAuthArtifacts.authFileName,
      );
      expect(dest, isNot(contains(r'\')));
      expect(
        String.fromCharCodes((await workFs.readBytes(dest))!),
        contains('access_token'),
      );
    },
  );

  test(
    'materializeFlashskyaiLlmConfig copies llm_config.json to work plane',
    () async {
      final homeFs = InMemoryFilesystem();
      final workFs = InMemoryFilesystem();
      final catalog = ControlPlaneProfilePaths(
        _memoryContext('/home-catalog', homeFs),
      );
      final work = ConfigProfileService(
        basePath: '/work',
        home: '/work-home',
        fs: workFs,
        storage: HomeStorage(_memoryContext('/work', workFs)),
        layout: _memoryContext('/work', workFs).layout,
      );
      final catalogLayout = RuntimeLayout(
        teampilotRoot: catalog.basePath,
        fs: homeFs,
      );
      await homeFs.ensureDir(
        homeFs.pathContext.dirname(catalogLayout.appFlashskyaiLlmConfigFile),
      );
      await homeFs.writeString(
        catalogLayout.appFlashskyaiLlmConfigFile,
        '{"providers":{"p":{"api_key":"k"}},"models":{}}',
      );

      expect(
        await CrossMachineCredentialBridge.materializeFlashskyaiLlmConfig(
          catalog: catalog,
          work: work,
        ),
        isTrue,
      );

      final workLayout = RuntimeLayout(
        teampilotRoot: work.basePath,
        fs: workFs,
      );
      expect(
        await workFs.readString(workLayout.appFlashskyaiLlmConfigFile),
        contains('k'),
      );
    },
  );
}
