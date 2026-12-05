part of 'security_plan_builder_test.dart';

void runSecurityPlanBuilderTrustTests() {
  for (final format in [TrustPolicyFormat.json, TrustPolicyFormat.toml]) {
    test(
      'trust $format merges existing metadata and requested directories',
      () async {
        final codec = _TrustCodec(format: format);
        final fileSystem = MemoryFileSystem(root: '/config');
        final existing = <String, Object?>{
          'unknown': {'preserve': true},
          'projects': {
            '/old': {'trusted': true},
          },
        };
        fileSystem.files['/config/trust.json'] = switch (format) {
          TrustPolicyFormat.json => const DartConfigFormatCodec().encodeJson(
            existing,
          ),
          TrustPolicyFormat.toml => const DartConfigFormatCodec().encodeToml(
            existing,
          ),
          TrustPolicyFormat.text => throw StateError('unreachable'),
        };
        final builder = _builder(codec: codec, fileSystem: fileSystem);
        final intent = _intent(
          security: SecurityPolicyRequest(
            policy: LaunchSecurityPolicy.fullAccess,
            trust: TrustPolicy(
              enabled: true,
              directories: [' /new ', '/new', ''],
            ),
          ),
        );

        final result = await builder.build(intent, _resourcePlan());
        final document = codec.lastMerged! as _TrustDocument;
        final projects = document.fields['projects'] as Map<String, Object?>;
        final operation = result.config.operations.last;
        final blob = result.config.blobs.last;

        if (format == TrustPolicyFormat.json) {
          expect(operation, isA<WriteJson>());
        } else {
          expect(operation, isA<WriteToml>());
        }
        expect(operation.id, 'trust');
        expect(projects.keys, containsAll(['/old', '/new']));
        expect(projects, hasLength(2));
        expect(document.fields['unknown'], {'preserve': true});
        expect(switch (format) {
          TrustPolicyFormat.json => const DartConfigFormatCodec().decodeJson(
            blob.bytes,
          ),
          TrustPolicyFormat.toml => const DartConfigFormatCodec().decodeToml(
            blob.bytes,
          ),
          TrustPolicyFormat.text => throw StateError('unreachable'),
        }, document.fields);
        expect(result.config.workRoot, rooted('/config'));
        expect(result.config.preconditions, [
          PathIsFile(
            path: rel('trust.json'),
            sha256: PlanBlob.fromBytes(
              fileSystem.files['/config/trust.json']!,
            ).digest,
          ),
        ]);
      },
    );
  }

  for (final link in [
    (
      codecPath: 'trust.json',
      linkPath: '/config/trust.json',
      target: '/outside/trust.json',
    ),
    (
      codecPath: 'nested/trust.json',
      linkPath: '/config/nested',
      target: '/outside',
    ),
  ]) {
    test('trust rejects symlink escape through ${link.codecPath}', () async {
      final fileSystem = MemoryFileSystem(root: '/config')
        ..directories.add('/outside')
        ..files['/outside/trust.json'] = const DartConfigFormatCodec()
            .encodeJson({'projects': <String, Object?>{}});
      await fileSystem.createSymlink(
        target: link.target,
        linkPath: link.linkPath,
      );

      await expectLater(
        _builder(
          codec: _TrustCodec(relativePath: link.codecPath),
          fileSystem: fileSystem,
        ).build(
          _intent(
            security: SecurityPolicyRequest(
              policy: LaunchSecurityPolicy.fullAccess,
              trust: TrustPolicy(enabled: true, directories: ['/work']),
            ),
          ),
          _resourcePlan(),
        ),
        _planFailure('trust_path_escape'),
      );
    });
  }

  test('trust plans reject writes after the merged document changes', () async {
    final codec = _TrustCodec();
    final fileSystem = MemoryFileSystem(root: '/config')
      ..files['/config/trust.json'] = const DartConfigFormatCodec().encodeJson({
        'projects': <String, Object?>{},
      });
    final builder = _builder(codec: codec, fileSystem: fileSystem);
    final first = await builder.build(
      _intent(
        security: SecurityPolicyRequest(
          policy: LaunchSecurityPolicy.fullAccess,
          trust: TrustPolicy(enabled: true, directories: ['/first']),
        ),
      ),
      _resourcePlan(),
    );
    final second = await builder.build(
      _intent(
        security: SecurityPolicyRequest(
          policy: LaunchSecurityPolicy.fullAccess,
          trust: TrustPolicy(enabled: true, directories: ['/second']),
        ),
      ),
      _resourcePlan(),
    );
    final applier = LocalPlanApplier(
      fileSystem: fileSystem,
      codec: const DartConfigFormatCodec(),
      stepRunner: RecordingStepRunner(),
      journal: MemoryJournalStore(),
      namespace: 'trust-test',
    );

    await applier.apply(first.config);
    await expectLater(
      applier.apply(second.config),
      throwsA(
        isA<PlanApplyException>().having(
          (error) => error.code,
          'code',
          'precondition_failed',
        ),
      ),
    );
  });
}

final class _ThrowingFileSystem implements AgentWritableFileSystem {
  const _ThrowingFileSystem();

  @override
  PathAddressing get addressing => PathAddressing.posix;

  @override
  Future<AgentFileStat> stat(String path) async =>
      throw StateError('Unexpected filesystem stat: $path');

  /// Every other member is a programming error too: a disabled policy must not
  /// touch the filesystem at all, and this fake exists to prove it.
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected filesystem call: ${invocation.memberName}');
}
