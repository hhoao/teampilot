import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_grok/teampilot_agent_grok.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'support/in_memory_filesystem.dart';

void main() {
  late InMemoryFilesystem fs;

  setUp(() {
    fs = InMemoryFilesystem();
  });

  group('GrokModelsSnapshot.fromProbe', () {
    test('keeps names, windows and per-model efforts', () {
      final snapshot = GrokModelsSnapshot.fromProbe(
        const AcpSessionProbeResult(
          configOptions: [],
          currentModelId: 'grok-4.7',
          models: [
            AcpProbeModel(
              id: 'grok-4.7',
              name: 'Grok 4.7',
              description: 'Latest frontier model',
              contextWindow: 256000,
              effortLevels: ['xhigh', 'high', 'medium', 'low'],
            ),
            AcpProbeModel(id: 'grok-4.5', name: 'Grok 4.5'),
          ],
        ),
      );

      expect(snapshot, isNotNull);
      expect(snapshot!.modelIds, ['grok-4.7', 'grok-4.5']);
      expect(snapshot.defaultModelId, 'grok-4.7');
      expect(snapshot.names['grok-4.7'], 'Grok 4.7');
      expect(snapshot.descriptions['grok-4.7'], 'Latest frontier model');
      expect(snapshot.contextWindows['grok-4.7'], 256000);
      expect(snapshot.effortOptions['grok-4.7'], ['xhigh', 'high', 'medium', 'low']);
    });

    test('is null when the agent reported no models', () {
      expect(
        GrokModelsSnapshot.fromProbe(
          const AcpSessionProbeResult(configOptions: []),
        ),
        isNull,
      );
    });
  });

  group('GrokModelsService', () {
    test('wires a lease shim for an OAuth seat and caches the catalog', () async {
      final authority = _FakeAuthority();
      var calls = 0;
      final service = GrokModelsService(
        fs: fs,
        basePath: '/app',
        authority: authority,
        opener:
            ({
              required executable,
              required probeHome,
              required environment,
              required timeout,
            }) async {
              calls++;
              expect(executable, 'grok');
              expect(probeHome, '/app/tmp/grok-models/xai/home');
              expect(environment['GROK_HOME'], probeHome);
              expect(environment['GROK_DISABLE_AUTOUPDATER'], '1');
              expect(environment, isNot(contains('XAI_API_KEY')));
              // `grok agent stdio` only accepts the lease through the external
              // auth provider, not a bare auth.json.
              final command =
                  environment[GrokConstants.authProviderCommandEnvKey];
              expect(command, isNotNull);
              expect(command, startsWith("sh '"));
              expect(
                fs.files[
                    '/app/tmp/grok-models/xai/home/auth.json'],
                isNull,
              );
              final shim = fs.files[
                  '/app/tmp/grok-models/xai/home/bin/teampilot-grok-models-auth'];
              expect(shim, contains('leased-token'));
              expect(shim, contains('expires_in'));
              return const GrokModelsSnapshot(
                modelIds: ['grok-4.7', 'grok-4.5'],
                defaultModelId: 'grok-4.7',
                names: {'grok-4.7': 'Grok 4.7'},
                contextWindows: {'grok-4.7': 256000},
                effortOptions: {
                  'grok-4.7': ['high', 'medium', 'low'],
                },
                configOptions: [
                  AcpConfigOptionDescriptor(
                    id: 'reasoning_effort',
                    name: 'Reasoning Effort',
                    category: 'thought_level',
                    isBoolean: false,
                    choices: [
                      AcpConfigChoiceDescriptor(value: 'high', name: 'High'),
                      AcpConfigChoiceDescriptor(value: 'low', name: 'Low'),
                    ],
                  ),
                ],
              );
            },
      );
      var notified = 0;
      service.catalogUpdates.addListener(() => notified++);

      await service.ensureLoaded(providerId: 'xai');

      expect(calls, 1);
      expect(authority.leasedProviderId, 'xai');
      expect(notified, 1);
      expect(service.modelIdsFor(providerId: 'xai'), ['grok-4.7', 'grok-4.5']);
      expect(service.defaultModelIdFor(providerId: 'xai'), 'grok-4.7');
      expect(
        service.modelNameFor(providerId: 'xai', modelId: 'grok-4.7'),
        'Grok 4.7',
      );
      expect(
        service.contextWindowFor(providerId: 'xai', modelId: 'grok-4.7'),
        256000,
      );
      expect(
        service.effortOptionsFor(providerId: 'xai', modelId: 'grok-4.7'),
        ['high', 'medium', 'low'],
      );
      expect(
        service.configOptionsFor(providerId: 'xai')?.map((o) => o.id),
        ['reasoning_effort'],
      );

      // A second call inside the TTL must not spawn another probe.
      await service.ensureLoaded(providerId: 'xai');
      expect(calls, 1);
    });

    test('an API-key row skips the lease and passes XAI_API_KEY', () async {
      final authority = _FakeAuthority();
      final service = GrokModelsService(
        fs: fs,
        basePath: '/app',
        authority: authority,
        opener:
            ({
              required executable,
              required probeHome,
              required environment,
              required timeout,
            }) async {
              expect(environment['XAI_API_KEY'], 'seat-key');
              expect(
                environment,
                isNot(contains(GrokConstants.authProviderCommandEnvKey)),
              );
              expect(
                fs.files.containsKey(
                  '/app/tmp/grok-models/xai/home/auth.json',
                ),
                isFalse,
              );
              return const GrokModelsSnapshot(modelIds: ['grok-4.7']);
            },
      );

      await service.ensureLoaded(
        providerId: 'xai',
        provider: const AppProviderConfig(
          id: 'xai',
          cli: AgentId('grok'),
          name: 'xAI',
          apiKey: 'seat-key',
        ),
      );

      expect(authority.leasedProviderId, isNull);
      expect(service.modelIdsFor(providerId: 'xai'), ['grok-4.7']);
    });

    test('a failed lease leaves the catalog empty', () async {
      final authority = _FakeAuthority(fail: true);
      var calls = 0;
      final service = GrokModelsService(
        fs: fs,
        basePath: '/app',
        authority: authority,
        opener:
            ({
              required executable,
              required probeHome,
              required environment,
              required timeout,
            }) async {
              calls++;
              return const GrokModelsSnapshot(modelIds: ['grok-4.7']);
            },
      );

      await service.ensureLoaded(providerId: 'xai');

      expect(calls, 0);
      expect(service.modelIdsFor(providerId: 'xai'), isEmpty);
    });

    test('reads a fresh disk cache without probing', () async {
      await fs.ensureDir('/app/cache/grok_models');
      await fs.atomicWrite(
        '/app/cache/grok_models/xai.json',
        jsonEncode({
          'fetchedAtMs': DateTime.now().millisecondsSinceEpoch,
          'modelIds': ['grok-4.7'],
          'defaultModelId': 'grok-4.7',
          'names': {'grok-4.7': 'Grok 4.7'},
        }),
      );
      var calls = 0;
      final service = GrokModelsService(
        fs: fs,
        basePath: '/app',
        authority: _FakeAuthority(),
        opener:
            ({
              required executable,
              required probeHome,
              required environment,
              required timeout,
            }) async {
              calls++;
              return null;
            },
      );

      await service.ensureLoaded(providerId: 'xai');

      expect(calls, 0);
      expect(service.modelIdsFor(providerId: 'xai'), ['grok-4.7']);
      expect(service.modelNameFor(providerId: 'xai', modelId: 'grok-4.7'), 'Grok 4.7');
    });

    test('the provider exposes the reported window but no override', () async {
      final service = GrokModelsService(
        fs: fs,
        basePath: '/app',
        authority: _FakeAuthority(),
        opener:
            ({
              required executable,
              required probeHome,
              required environment,
              required timeout,
            }) async => const GrokModelsSnapshot(
              modelIds: ['grok-4.7'],
              contextWindows: {'grok-4.7': 256000},
            ),
      );
      await service.ensureLoaded(providerId: 'xai');

      final capability = GrokProviderCapability(modelsService: service);
      expect(capability.supportsContextWindowOverride, isFalse);
      expect(
        capability.reportedContextWindow(
          providerId: 'xai',
          modelId: 'grok-4.7',
        ),
        256000,
      );
    });
  });
}

final class _FakeAuthority implements AgentOAuthCredentialAuthority {
  _FakeAuthority({this.fail = false});

  final bool fail;
  String? leasedProviderId;

  @override
  Future<CredentialLease> lease({
    required String providerId,
    required String sessionId,
    bool forceRefresh = false,
  }) async {
    if (fail) throw const CredentialUnavailableException(CredentialHealth.missing);
    leasedProviderId = providerId;
    return CredentialLease(
      accessToken: 'leased-token',
      expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
      epoch: 1,
    );
  }

  @override
  Future<bool> importLegacyAuthJson(String providerId) async => false;

  @override
  Future<CredentialHealth> status(String providerId) async =>
      CredentialHealth.missing;

  @override
  Future<bool> recover(String providerId, String sessionId) async => false;

  @override
  Future<bool> importFromLogin(String providerId, List<int> bytes) async =>
      false;

  @override
  Future<void> revoke(String providerId) async {}
}
