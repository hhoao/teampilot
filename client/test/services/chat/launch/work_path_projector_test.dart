import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/services/chat/launch/staging/manifest/apply_plan.dart';
import 'package:teampilot/services/chat/launch/staging/manifest/work_path_projector.dart';
import 'package:teampilot/services/chat/launch/staging/manifest/work_plane_applier.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show PathAddressing, RootedPath;

import '../../../support/in_memory_filesystem.dart';

/// The work root as the applier receives it: parsed on the work plane, not
/// borrowed from the plan, so the applier's root check still has something to
/// check.
RootedPath _workRoot(String spelled) =>
    RootedPath.inPlane(spelled, addressing: PathAddressing.posix);

void main() {
  test('same-host remote copy emits server-side ops without blobs', () async {
    final fs = InMemoryFilesystem();
    await fs.writeString('/w/cache/foo/a.txt', 'A');
    await fs.writeString('/w/cache/foo/.git/HEAD', 'ref: x');

    final manifest = LaunchManifest()
      ..copyFile(source: '/w/cache/foo/a.txt', destination: '/w/session/a.txt')
      ..copyTree(source: '/w/cache/foo', destination: '/w/session/foo');
    final built = await buildApplyPlan(
      manifest: manifest,
      sourceFs: fs,
      workFs: fs,
      homeRoot: '/w',
      workRoot: '/w',
      serverSideCopyOverride: true,
    );

    expect(
      built.plan.ops.whereType<ApplyCopyFile>().single.destination.canonical,
      '/w/session/a.txt',
    );
    expect(
      built.plan.ops.whereType<ApplyCopyTree>().single.source.canonical,
      '/w/cache/foo',
    );
    expect(built.plan.ops.whereType<ApplyTree>(), isEmpty);
    expect(built.plan.ops.whereType<ApplyWriteBlob>(), isEmpty);
  });

  test('copyTree skips VCS metadata segments', () async {
    final sourceFs = InMemoryFilesystem();
    final workFs = InMemoryFilesystem();
    await sourceFs.writeString('/h/plugins/installed/foo/a.txt', 'A');
    await sourceFs.writeString('/h/plugins/installed/foo/.git/HEAD', 'ref: x');
    await sourceFs.writeString(
      '/h/plugins/installed/foo/.git/objects/x',
      'blob',
    );
    final manifest = LaunchManifest()
      ..copyTree(
        source: '/h/plugins/installed/foo',
        destination: '/w/sessions/pool/foo',
      );
    final built = await buildApplyPlan(
      manifest: manifest,
      sourceFs: sourceFs,
      workFs: workFs,
      homeRoot: '/h',
      workRoot: '/w',
    );
    final tree = built.plan.ops.whereType<ApplyTree>().single;
    expect(tree.entries.map((e) => e.rel.canonical), ['a.txt']);
  });

  test('shared bundle is seeded once, then only re-linked', () async {
    final sourceFs = InMemoryFilesystem();
    final workFs = InMemoryFilesystem();
    await sourceFs.writeString('/h/plugins/installed/foo/a.txt', 'A');
    await sourceFs.writeString('/h/plugins/installed/foo/.git/HEAD', 'ref: x');
    const linkPath = '/w/sessions/s/runtime/claude/plugins/foo';
    final manifest = LaunchManifest()
      ..symlink(linkPath: linkPath, target: '/h/plugins/installed/foo');

    final first = await buildApplyPlan(
      manifest: manifest,
      sourceFs: sourceFs,
      workFs: workFs,
      homeRoot: '/h',
      workRoot: '/w',
    );
    final tree = first.plan.ops.whereType<ApplyTree>().single;
    expect(tree.dest.canonical, startsWith('/w/.teampilot-bundles/'));
    expect(tree.dest.canonical, endsWith('/plugins/installed/foo'));
    // Git metadata never leaves the control plane.
    expect(tree.entries.map((e) => e.rel.canonical), ['a.txt']);
    final stampOp = first.plan.ops.whereType<ApplyWriteBlob>().single;
    expect(
      stampOp.path.canonical,
      '${tree.dest.canonical}/.teampilot-bundle-stamp',
    );
    final link = first.plan.ops.whereType<ApplySymlink>().single;
    expect(link.linkPath.canonical, linkPath);
    expect(link.target.canonical, tree.dest.canonical);

    await WorkPlaneApplier(
      fs: workFs,
      blobs: first.blobs,
      workRoot: _workRoot('/w'),
    ).apply(first.plan);
    expect(await workFs.readString('${tree.dest.canonical}/a.txt'), 'A');
    expect(await workFs.readString('${tree.dest.canonical}/.git/HEAD'), isNull);

    final second = await buildApplyPlan(
      manifest: manifest,
      sourceFs: sourceFs,
      workFs: workFs,
      homeRoot: '/h',
      workRoot: '/w',
    );
    expect(second.plan.ops.whereType<ApplyTree>(), isEmpty);
    expect(second.plan.ops.whereType<ApplyWriteBlob>(), isEmpty);
    expect(second.plan.ops.whereType<ApplyRemove>(), isEmpty);
    final secondLink = second.plan.ops.whereType<ApplySymlink>().single;
    expect(secondLink.target.canonical, tree.dest.canonical);
  });

  test(
    'changed shared bundle seeds a new generation without deleting',
    () async {
      final sourceFs = InMemoryFilesystem();
      final workFs = InMemoryFilesystem();
      await sourceFs.writeString('/h/skills/installed/foo/SKILL.md', '# one');
      final manifest = LaunchManifest()
        ..symlink(
          linkPath: '/w/sessions/s/runtime/claude/skills/foo',
          target: '/h/skills/installed/foo',
        );

      final first = await buildApplyPlan(
        manifest: manifest,
        sourceFs: sourceFs,
        workFs: workFs,
        homeRoot: '/h',
        workRoot: '/w',
      );
      await WorkPlaneApplier(
        fs: workFs,
        blobs: first.blobs,
        workRoot: _workRoot('/w'),
      ).apply(first.plan);
      final firstTree = first.plan.ops.whereType<ApplyTree>().single;

      await sourceFs.writeString(
        '/h/skills/installed/foo/SKILL.md',
        '# v2 changed',
      );
      final second = await buildApplyPlan(
        manifest: manifest,
        sourceFs: sourceFs,
        workFs: workFs,
        homeRoot: '/h',
        workRoot: '/w',
      );
      final tree = second.plan.ops.whereType<ApplyTree>().single;
      expect(tree.dest.canonical, isNot(firstTree.dest.canonical));
      expect(tree.dest.canonical, endsWith('/skills/installed/foo'));
      // No destructive remove: a session still running from the old generation
      // keeps its tree.
      expect(second.plan.ops.whereType<ApplyRemove>(), isEmpty);
      final link = second.plan.ops.whereType<ApplySymlink>().single;
      expect(link.target.canonical, tree.dest.canonical);
      expect(
        await second.blobs.open(tree.entries.single.sha256),
        utf8.encode('# v2 changed'),
      );
    },
  );

  test(
    'mutable per-session state is not seeded into the shared plane',
    () async {
      final sourceFs = InMemoryFilesystem();
      final workFs = InMemoryFilesystem();
      await sourceFs.writeString(
        '/h/identities-runtime/p/home/.claude.json',
        '{"t":1}',
      );
      final manifest = LaunchManifest()
        ..symlink(
          linkPath: '/w/sessions/s/runtime/claude/home/.claude.json',
          target: '/h/identities-runtime/p/home/.claude.json',
        );
      final built = await buildApplyPlan(
        manifest: manifest,
        sourceFs: sourceFs,
        workFs: workFs,
        homeRoot: '/h',
        workRoot: '/w',
      );
      expect(built.plan.ops.whereType<ApplyTree>(), isEmpty);
      expect(built.plan.ops.whereType<ApplySymlink>(), isEmpty);
      final op = built.plan.ops.single as ApplyWriteBlob;
      expect(
        op.path.canonical,
        '/w/sessions/s/runtime/claude/home/.claude.json',
      );
    },
  );

  test('copyTree of provided install dir becomes symlink', () async {
    final sourceFs = InMemoryFilesystem();
    final workFs = InMemoryFilesystem();
    await sourceFs.writeString('/h/plugins/installed/foo/a.txt', 'A');
    await workFs.ensureDir('/w/plugins/installed/foo');
    final manifest = LaunchManifest()
      ..copyTree(
        source: '/h/plugins/installed/foo',
        destination: '/w/sessions/pool/foo',
      );
    final built = await buildApplyPlan(
      manifest: manifest,
      sourceFs: sourceFs,
      workFs: workFs,
      homeRoot: '/h',
      workRoot: '/w',
    );
    expect(built.providedLinks, 1);
    expect(built.plan.ops, hasLength(1));
    final op = built.plan.ops.single as ApplySymlink;
    expect(op.linkPath.canonical, '/w/sessions/pool/foo');
    expect(op.target.canonical, '/w/plugins/installed/foo');
  });

  test('copyTree when work dir missing seeds a shared generation', () async {
    final sourceFs = InMemoryFilesystem();
    final workFs = InMemoryFilesystem();
    await sourceFs.writeBytes('/h/plugins/installed/foo/bin.dat', [0, 1, 255]);
    final manifest = LaunchManifest()
      ..copyTree(
        source: '/h/plugins/installed/foo',
        destination: '/w/sessions/pool/foo',
      );
    final built = await buildApplyPlan(
      manifest: manifest,
      sourceFs: sourceFs,
      workFs: workFs,
      homeRoot: '/h',
      workRoot: '/w',
    );
    expect(built.providedLinks, 1);
    final tree = built.plan.ops.whereType<ApplyTree>().single;
    expect(tree.dest.canonical, startsWith('/w/.teampilot-bundles/'));
    expect(tree.dest.canonical, endsWith('/plugins/installed/foo'));
    expect(tree.entries.single.rel.canonical, 'bin.dat');
    final bytes = await built.blobs.open(tree.entries.single.sha256);
    expect(bytes, [0, 1, 255]);
    final link = built.plan.ops.whereType<ApplySymlink>().single;
    expect(link.linkPath.canonical, '/w/sessions/pool/foo');
    expect(link.target.canonical, tree.dest.canonical);
  });

  test('provided copyTree is materialized when later op mutates it', () async {
    final sourceFs = InMemoryFilesystem();
    final workFs = InMemoryFilesystem();
    await sourceFs.writeString('/h/plugins/installed/foo/a.txt', 'A');
    await workFs.ensureDir('/w/plugins/installed/foo');
    final manifest = LaunchManifest()
      ..copyTree(source: '/h/plugins/installed/foo', destination: '/w/sess/foo')
      ..writeFile('/w/sess/foo/stamp.json', '{}');

    final built = await buildApplyPlan(
      manifest: manifest,
      sourceFs: sourceFs,
      workFs: workFs,
      homeRoot: '/h',
      workRoot: '/w',
    );

    expect(built.providedLinks, 0);
    expect(built.plan.ops.whereType<ApplySymlink>(), isEmpty);
    expect(built.plan.ops.whereType<ApplyTree>(), hasLength(1));
    expect(built.plan.ops.whereType<ApplyWriteInline>(), hasLength(1));
  });

  test('same path string different file bytes is not provided', () async {
    final sourceFs = InMemoryFilesystem();
    final workFs = InMemoryFilesystem();
    await sourceFs.writeString('/tp/a.txt', 'local');
    await workFs.writeString('/tp/a.txt', 'remote');
    final manifest = LaunchManifest()
      ..copyFile(source: '/tp/a.txt', destination: '/tp/sess/a.txt');
    final built = await buildApplyPlan(
      manifest: manifest,
      sourceFs: sourceFs,
      workFs: workFs,
      homeRoot: '/tp',
      workRoot: '/tp',
    );
    expect(built.providedLinks, 0);
    expect(built.plan.ops.single, isA<ApplyWriteBlob>());
  });

  test('copyFilePrivate carries 0600 into the blob write', () async {
    final sourceFs = InMemoryFilesystem();
    final workFs = InMemoryFilesystem();
    await sourceFs.writeBytes('/h/providers/qoder/work/user', [85, 83, 69, 82]);
    final manifest = LaunchManifest()
      ..copyFilePrivate(
        source: '/h/providers/qoder/work/user',
        destination: '/w/sessions/s/runtime/qoder/.auth/user',
      );
    final built = await buildApplyPlan(
      manifest: manifest,
      sourceFs: sourceFs,
      workFs: workFs,
      homeRoot: '/h',
      workRoot: '/w',
    );
    final op = built.plan.ops.whereType<ApplyWriteBlob>().single;
    expect(op.path.canonical, '/w/sessions/s/runtime/qoder/.auth/user');
    expect(op.mode, applyPlanPrivateFileMode);
  });

  test('writeFile at 4096 stays inline; 4097 is blob', () async {
    final fs = InMemoryFilesystem();
    final manifest = LaunchManifest()
      ..writeFile('/w/small.txt', 'a' * 4096)
      ..writeFile('/w/big.txt', 'a' * 4097);
    final built = await buildApplyPlan(
      manifest: manifest,
      sourceFs: fs,
      workFs: fs,
      homeRoot: '/w',
      workRoot: '/w',
    );
    expect(built.plan.ops[0], isA<ApplyWriteInline>());
    expect(built.plan.ops[1], isA<ApplyWriteBlob>());
  });

  test('unprojectable symlink target fails staging', () async {
    final fs = InMemoryFilesystem();
    final manifest = LaunchManifest()
      ..symlink(linkPath: '/w/l', target: '/not/in/roots');
    expect(
      () => buildApplyPlan(
        manifest: manifest,
        sourceFs: fs,
        workFs: fs,
        homeRoot: '/h',
        workRoot: '/w',
      ),
      throwsStateError,
    );
  });

  test('unprojectable symlink to a directory becomes a hashed tree', () async {
    final sourceFs = InMemoryFilesystem();
    final workFs = InMemoryFilesystem();
    await sourceFs.writeBytes('/home/hhoa/.cursor/plugins/cache/plug.bin', [
      9,
      8,
      7,
    ]);
    final manifest = LaunchManifest()
      ..symlink(
        linkPath: '/w/sessions/s/runtime/cursor/home/.cursor/plugins/cache',
        target: '/home/hhoa/.cursor/plugins/cache',
      );
    final built = await buildApplyPlan(
      manifest: manifest,
      sourceFs: sourceFs,
      workFs: workFs,
      homeRoot: '/h',
      workRoot: '/w',
    );
    expect(built.providedLinks, 0);
    expect(built.plan.ops.whereType<ApplySymlink>(), isEmpty);
    final tree = built.plan.ops.whereType<ApplyTree>().single;
    expect(
      tree.dest.canonical,
      '/w/sessions/s/runtime/cursor/home/.cursor/plugins/cache',
    );
    expect(tree.entries.single.rel.canonical, 'plug.bin');
    expect(await built.blobs.open(tree.entries.single.sha256), [9, 8, 7]);
  });

  test(
    'projectable symlink whose target is missing on workFs is materialized',
    () async {
      final sourceFs = InMemoryFilesystem();
      final workFs = InMemoryFilesystem();
      const target =
          '/tp/identities-runtime/p/home/.cursor/agent-cli-state.json';
      const linkPath =
          '/tp/workspace/workspaces/ws/sessions/s/runtime/cursor/home/'
          '.cursor/agent-cli-state.json';
      await sourceFs.writeString(target, '{"hasShownAgentCommandTip":true}');
      final manifest = LaunchManifest()
        ..symlink(linkPath: linkPath, target: target);
      final built = await buildApplyPlan(
        manifest: manifest,
        sourceFs: sourceFs,
        workFs: workFs,
        homeRoot: '/tp',
        workRoot: '/tp',
      );
      expect(built.providedLinks, 0);
      expect(built.plan.ops.whereType<ApplySymlink>(), isEmpty);
      final op = built.plan.ops.single as ApplyWriteBlob;
      expect(op.path.canonical, linkPath);
      expect(
        await built.blobs.open(op.sha256),
        utf8.encode('{"hasShownAgentCommandTip":true}'),
      );
    },
  );

  test(
    'symlink to a workRoot path created in the same plan stays a link',
    () async {
      final sourceFs = InMemoryFilesystem();
      final workFs = InMemoryFilesystem();
      const catalog =
          '/tp/workspace/ws/sessions/s/runtime/cursor/home/.cursor/'
          '.teampilot-managed/teampilot-catalog';
      const linkPath =
          '/tp/workspace/ws/sessions/s/runtime/cursor/home/.cursor/skills/'
          'teampilot-catalog';
      final manifest = LaunchManifest()
        ..ensureDir(catalog)
        ..writeFile('$catalog/SKILL.md', '# catalog')
        ..symlink(linkPath: linkPath, target: catalog);
      final built = await buildApplyPlan(
        manifest: manifest,
        sourceFs: sourceFs,
        workFs: workFs,
        homeRoot: '/tp',
        workRoot: '/tp',
      );
      expect(built.providedLinks, 0);
      final op = built.plan.ops.whereType<ApplySymlink>().single;
      expect(op.linkPath.canonical, linkPath);
      expect(op.target.canonical, catalog);
      expect(
        built.plan.ops.whereType<ApplyWriteInline>().map(
          (e) => e.path.canonical,
        ),
        ['$catalog/SKILL.md'],
      );
    },
  );

  test('symlink to a child of a plan copyTree dest stays a link', () async {
    final sourceFs = InMemoryFilesystem();
    final workFs = InMemoryFilesystem();
    const installed = '/tp/plugins/installed/superpowers';
    const plugin =
        '/tp/workspace/ws/sessions/s/runtime/cursor/plugins/'
        'anthropics__claude-plugins-official__superpowers';
    const skills = '$plugin/skills';
    const linkPath =
        '/tp/workspace/ws/sessions/s/runtime/cursor/home/.cursor/skills/'
        'superpowers';
    await sourceFs.writeString('$installed/skills/x/SKILL.md', '# x');
    final manifest = LaunchManifest()
      ..copyTree(source: installed, destination: plugin)
      ..symlink(linkPath: linkPath, target: skills);
    final built = await buildApplyPlan(
      manifest: manifest,
      sourceFs: sourceFs,
      workFs: workFs,
      homeRoot: '/tp',
      workRoot: '/tp',
    );
    final op = built.plan.ops.whereType<ApplySymlink>().firstWhere(
      (e) => e.linkPath.canonical == linkPath,
    );
    expect(op.linkPath.canonical, linkPath);
    expect(op.target.canonical, skills);
  });

  test('symlink to a child of a plan overlay symlink stays a link', () async {
    final sourceFs = InMemoryFilesystem();
    final workFs = InMemoryFilesystem();
    const installed = '/tp/plugins/installed/superpowers';
    const plugin =
        '/tp/workspace/ws/sessions/s/runtime/cursor/plugins/'
        'anthropics__claude-plugins-official__superpowers';
    const skills = '$plugin/skills';
    const linkPath =
        '/tp/workspace/ws/sessions/s/runtime/cursor/home/.cursor/skills/'
        'superpowers';
    await sourceFs.writeString('$installed/skills/x/SKILL.md', '# x');
    final manifest = LaunchManifest()
      ..symlink(linkPath: plugin, target: installed)
      ..symlink(linkPath: linkPath, target: skills);
    final built = await buildApplyPlan(
      manifest: manifest,
      sourceFs: sourceFs,
      workFs: workFs,
      homeRoot: '/tp',
      workRoot: '/tp',
    );
    expect(
      built.plan.ops.whereType<ApplySymlink>().map((e) => e.linkPath.canonical),
      contains(linkPath),
    );
    expect(
      built.plan.ops.whereType<ApplySymlink>().map((e) => e.target.canonical),
      contains(skills),
    );
  });

  test(
    'projectable symlink whose target exists on workFs stays a provided link',
    () async {
      final fs = InMemoryFilesystem();
      const target =
          '/tp/identities-runtime/p/home/.cursor/agent-cli-state.json';
      const linkPath =
          '/tp/workspace/workspaces/ws/sessions/s/runtime/cursor/home/'
          '.cursor/agent-cli-state.json';
      await fs.writeString(target, '{"hasShownAgentCommandTip":true}');
      final manifest = LaunchManifest()
        ..symlink(linkPath: linkPath, target: target);
      final built = await buildApplyPlan(
        manifest: manifest,
        sourceFs: fs,
        workFs: fs,
        homeRoot: '/tp',
        workRoot: '/tp',
      );
      expect(built.providedLinks, 1);
      final op = built.plan.ops.single as ApplySymlink;
      expect(op.linkPath.canonical, linkPath);
      expect(op.target.canonical, target);
    },
  );

  test('dangling workRoot cache file symlink is kept for first fill', () async {
    final sourceFs = InMemoryFilesystem();
    final workFs = InMemoryFilesystem();
    const cache =
        '/tp/workspace/cache/cli/cursor/cursor-account2/statsig-cache.json';
    const linkPath =
        '/tp/workspace/ws/sessions/s/runtime/cursor/home/.cursor/'
        'statsig-cache.json';
    final manifest = LaunchManifest()
      ..ensureDir('/tp/workspace/cache/cli/cursor/cursor-account2')
      ..symlink(linkPath: linkPath, target: cache);
    final built = await buildApplyPlan(
      manifest: manifest,
      sourceFs: sourceFs,
      workFs: workFs,
      homeRoot: '/tp',
      workRoot: '/tp',
    );
    final op = built.plan.ops.whereType<ApplySymlink>().single;
    expect(op.linkPath.canonical, linkPath);
    expect(op.target.canonical, cache);
  });

  test('unprojectable symlink to a file becomes a blob write', () async {
    final sourceFs = InMemoryFilesystem();
    final workFs = InMemoryFilesystem();
    await sourceFs.writeBytes('/home/alice/.claude.json', [0, 1, 255]);
    final manifest = LaunchManifest()
      ..symlink(
        linkPath: '/w/home/.claude.json',
        target: '/home/alice/.claude.json',
      );
    final built = await buildApplyPlan(
      manifest: manifest,
      sourceFs: sourceFs,
      workFs: workFs,
      homeRoot: '/h',
      workRoot: '/w',
    );
    expect(built.plan.ops.single, isA<ApplyWriteBlob>());
    final op = built.plan.ops.single as ApplyWriteBlob;
    expect(op.path.canonical, '/w/home/.claude.json');
    expect(await built.blobs.open(op.sha256), [0, 1, 255]);
  });

  test(
    'copyTree into Windows CLI runtime home identity-projects outside workRoot',
    () async {
      final ctx = p.Context(style: p.Style.windows);
      final sourceFs = InMemoryFilesystem(pathContext: ctx);
      final workFs = InMemoryFilesystem(pathContext: ctx);
      const workRoot = r'C:\tp\app-data';
      final physical = ctx.join(
        r'C:\Users\runneradmin\AppData\Local\com.hhoa.teampilot',
        WindowsCliRuntimeJunction.runtimeHomesDirName,
        'cursor',
        '5adc1e2fd5ca4d61',
        'home',
      );
      await sourceFs.writeString(ctx.join(physical, '.cursor', 'a.txt'), 'x');
      final manifest = LaunchManifest()
        ..copyTree(source: physical, destination: physical);
      final built = await buildApplyPlan(
        manifest: manifest,
        sourceFs: sourceFs,
        workFs: workFs,
        homeRoot: workRoot,
        workRoot: workRoot,
      );
      final tree = built.plan.ops.whereType<ApplyTree>().single;
      expect(tree.dest.canonical, ctx.normalize(physical));
      expect(tree.entries.single.rel.canonical, '.cursor/a.txt');
    },
  );

  test('copyTree source missing on disk becomes ensureDir of dest', () async {
    final ctx = p.Context(style: p.Style.windows);
    final sourceFs = InMemoryFilesystem(pathContext: ctx);
    final workFs = InMemoryFilesystem(pathContext: ctx);
    const workRoot = r'C:\tp\app-data';
    final canonical = ctx.join(
      workRoot,
      r'workspace\workspaces\ws\sessions\s\runtime\cursor\home',
    );
    final physical = ctx.join(
      r'C:\Users\RUNNER~1\AppData\Local\com.hhoa.teampilot',
      WindowsCliRuntimeJunction.runtimeHomesDirName,
      'cursor',
      '8f573239deadbeef',
      'home',
    );
    final manifest = LaunchManifest()
      ..copyTree(source: canonical, destination: physical);
    final built = await buildApplyPlan(
      manifest: manifest,
      sourceFs: sourceFs,
      workFs: workFs,
      homeRoot: workRoot,
      workRoot: workRoot,
    );
    expect(built.plan.ops.single, isA<ApplyEnsureDir>());
    expect(
      (built.plan.ops.single as ApplyEnsureDir).path.canonical,
      ctx.normalize(physical),
    );
  });

  test(
    'Windows home to posix work plane keeps posix workRoot for apply',
    () async {
      final windows = p.Context(style: p.Style.windows);
      final posix = p.Context(style: p.Style.posix);
      final sourceFs = InMemoryFilesystem(pathContext: windows);
      final workFs = InMemoryFilesystem(pathContext: posix);
      const homeRoot = r'C:\Users\runner\AppData\Local\teampilot';
      const workRoot = '/home/testuser/.local/share/com.hhoa.teampilot';
      const settings =
          '$workRoot/workspace/workspaces/ws/sessions/s/runtime/'
          'developer/claude/settings/developer.json';
      final manifest = LaunchManifest()..writeFile(settings, '{"hooks":[]}');
      final built = await buildApplyPlan(
        manifest: manifest,
        sourceFs: sourceFs,
        workFs: workFs,
        homeRoot: homeRoot,
        workRoot: workRoot,
      );
      expect(built.plan.workRoot.canonical, workRoot);
      await WorkPlaneApplier(
        fs: workFs,
        blobs: built.blobs,
        workRoot: _workRoot(workRoot),
      ).apply(built.plan);
      expect(await workFs.readString(settings), '{"hooks":[]}');
    },
  );

  test(
    'posix work plane projects Windows-mangled work symlink targets',
    () async {
      final windows = p.Context(style: p.Style.windows);
      final posix = p.Context(style: p.Style.posix);
      final sourceFs = InMemoryFilesystem(pathContext: windows);
      final workFs = InMemoryFilesystem(pathContext: posix);
      const homeRoot = r'C:\Users\runner\AppData\Local\teampilot';
      const workRoot = '/home/testuser/.local/share/com.hhoa.teampilot';
      const agents = '$workRoot/cli-defaults/claude/agents';
      const mangledAgents =
          r'\home\testuser\.local\share\com.hhoa.teampilot\cli-defaults\claude\agents';
      const sessionAgents =
          '$workRoot/workspace/workspaces/ws/sessions/s/runtime/claude/agents';
      final manifest = LaunchManifest()
        ..ensureDir(agents)
        ..symlink(linkPath: sessionAgents, target: mangledAgents);
      final built = await buildApplyPlan(
        manifest: manifest,
        sourceFs: sourceFs,
        workFs: workFs,
        homeRoot: homeRoot,
        workRoot: workRoot,
      );
      final link = built.plan.ops.whereType<ApplySymlink>().single;
      expect(link.linkPath.canonical, sessionAgents);
      expect(link.target.canonical, agents);
    },
  );
}
