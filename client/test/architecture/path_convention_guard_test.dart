import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Architectural guard for the two-axis path model.
///
/// Addressing (windows | posix) is a property of the filesystem that owns the
/// bytes; dialect (windows | msys | wsl | posix) is a property of the process
/// that spells them. Both are declared by their owner, never inferred from the
/// shape of a path string. These assertions fail the build when a shortcut
/// reappears.
void main() {
  late final List<File> sources = _sourceFiles();

  test('no layer infers a path convention from a string', () {
    const forbidden = <String>[
      'planPathStyleForPath',
      'pathStyleForPath',
      'guessPathStyle',
    ];
    final offenders = <String>[];
    for (final file in sources) {
      final text = file.readAsStringSync();
      for (final token in forbidden) {
        if (text.contains(token)) {
          offenders.add('${_relativePath(file)} -> $token');
        }
      }
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'Path convention must come from AgentFileSystem.addressing or the '
          'resolved PathDialect, never from a path string. Offenders: '
          '${offenders.join(', ')}',
    );
  });

  test('drive-letter and /mnt/ conversions exist only in PathProjection', () {
    final bodyDeclaration = RegExp(
      r'String\??\s+(windowsPathToWsl|wslPathToWindows|windowsToMsys|'
      r'msysToWindows|windowsToWsl|wslToWindows)\s*\([^)]*\)\s*\{',
    );
    final mntPattern = RegExp(r'RegExp\([^)\n]*mnt/');
    final offenders = <String>[];
    for (final file in sources) {
      if (_relativePath(file).endsWith('path_convention.dart')) continue;
      final text = file.readAsStringSync();
      if (bodyDeclaration.hasMatch(text)) {
        offenders.add('${_relativePath(file)} -> re-implemented conversion');
      }
      if (mntPattern.hasMatch(text)) {
        offenders.add('${_relativePath(file)} -> ad-hoc /mnt/ parsing');
      }
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'Path spelling belongs to PathProjection; a converter must delegate '
          'rather than re-parse. Offenders: ${offenders.join(', ')}',
    );
  });

  test('plans and launch targets carry no path convention field', () {
    final applyPlan = _contractsFile('apply_plan.dart');
    final launchTarget = _contractsFile('launch_target.dart');
    expect(
      applyPlan.readAsStringSync(),
      isNot(contains('pathStyle')),
      reason: 'ApplyPlan must not declare or serialize a path convention',
    );
    expect(
      launchTarget.readAsStringSync(),
      isNot(contains('pathStyle')),
      reason: 'WorkTargetRef must not let a caller assert a path convention',
    );
  });

  test('the filesystem port is the authority for addressing', () {
    final ports = _contractsFile('apply_ports.dart');
    expect(
      ports.readAsStringSync(),
      contains('PathAddressing get addressing'),
      reason:
          'AgentFileSystem must require addressing so every plane answers it',
    );
  });

  test('the plan model addresses files with values, not strings', () {
    // `workRoot` is absolute and every operation path is relative; merging the
    // two back into String makes that structure unverifiable again.
    const forbidden = <String>[
      'final String path;',
      'final String workRoot;',
      'final String from;',
      'final String to;',
      'final String source;',
    ];
    final offenders = <String>[];
    for (final name in ['apply_plan.dart', 'config_operation.dart']) {
      final text = _contractsFile(name).readAsStringSync();
      for (final field in forbidden) {
        if (text.contains(field)) offenders.add('$name -> $field');
      }
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'RootedPath/RelativePath are the only path fields a plan may carry. '
          'Offenders: ${offenders.join(', ')}',
    );
  });

  test('the staging plan model carries path values, not strings', () {
    // The staging model is the second plan: it describes work-machine writes
    // with the same root-plus-relative structure, so it must carry the same
    // values instead of re-checking NUL, `..` and containment on strings.
    const forbidden = <String>[
      'final String path;',
      'final String workRoot;',
      'final String from;',
      'final String to;',
      'final String source;',
      'final String destination;',
      'final String linkPath;',
      'final String target;',
      'final String rel;',
    ];
    final text = File(
      'lib/services/chat/launch/staging/manifest/apply_plan.dart',
    ).readAsStringSync();
    final offenders = [
      for (final field in forbidden)
        if (text.contains(field)) field,
    ];
    expect(
      offenders,
      isEmpty,
      reason:
          'The staging model must carry RootedPath/RelativePath/SymlinkTarget, '
          'not String paths. Offenders: ${offenders.join(', ')}',
    );
  });

  test('only the value type spells a path for a dialect', () {
    final offenders = <String>[];
    for (final file in sources) {
      final path = _relativePath(file);
      if (!path.startsWith('lib/') &&
          !path.startsWith('packages/teampilot-agent-runtime/lib/')) {
        continue;
      }
      final text = file.readAsStringSync();
      if (text.contains('PathProjection.spell(')) {
        offenders.add(path);
      }
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'Dialect spelling belongs to RootedPath.render; a caller holding a '
          'bare string is holding an unverified plane. Offenders: '
          '${offenders.join(', ')}',
    );
  });

  test('runtime never asks a string whether it is absolute', () {
    final offenders = <String>[];
    for (final file in sources) {
      final path = _relativePath(file);
      if (!path.startsWith('packages/teampilot-agent-runtime/lib/')) continue;
      if (file.readAsStringSync().contains('isAbsolute')) {
        offenders.add(path);
      }
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'Absoluteness is a construction rule of RootedPath, not a question '
          'to ask a string at apply time. Offenders: ${offenders.join(', ')}',
    );
  });
}

List<File> _sourceFiles() {
  final roots = <Directory>[Directory('lib')];
  final packages = Directory('packages');
  if (packages.existsSync()) {
    for (final entity in packages.listSync(followLinks: false)) {
      if (entity is! Directory) continue;
      // Only first-party packages; vendored ones (xterm, alacritty, ...) have
      // their own conventions and their own build output on disk.
      if (!entity.path
          .replaceAll(r'\', '/')
          .split('/')
          .last
          .startsWith('teampilot')) {
        continue;
      }
      final lib = Directory('${entity.path}/lib');
      if (lib.existsSync()) roots.add(lib);
    }
  }
  final files = <File>[];
  for (final root in roots) {
    final Iterable<FileSystemEntity> entities;
    try {
      entities = root.listSync(recursive: true, followLinks: false);
    } on FileSystemException {
      continue;
    }
    for (final entity in entities) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/');
      if (path.contains('/build/') || path.contains('/.dart_tool/')) continue;
      files.add(entity);
    }
  }
  return files;
}

File _contractsFile(String name) {
  final candidates = [
    File('packages/teampilot-agent-contracts/lib/src/$name'),
    File('packages/teampilot-agent-contracts/lib/src/security/$name'),
  ];
  for (final candidate in candidates) {
    if (candidate.existsSync()) return candidate;
  }
  fail('contracts file not found: $name');
}

String _relativePath(File file) => file.path.replaceAll(r'\', '/');
