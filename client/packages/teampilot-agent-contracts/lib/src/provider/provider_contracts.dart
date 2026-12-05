import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import '../apply_ports.dart';
import 'credential_contracts.dart';
import 'provider_config.dart';

/// Injected inputs for discovering providers from an agent's native config.
final class ProviderCatalogRequest extends Equatable {
  ProviderCatalogRequest({
    required this.fs,
    required this.homeDirectory,
    required this.cwd,
    required Map<String, String> environment,
    this.now,
  }) : environment = Map.unmodifiable(environment);

  final AgentFileSystem fs;
  final String homeDirectory;
  final String cwd;
  final Map<String, String> environment;
  final DateTime? now;

  @override
  List<Object?> get props => [fs, homeDirectory, cwd, environment, now];
}

/// Immutable provider discovery result. An empty available result is distinct
/// from an unsupported capability or missing required configuration.
final class ProviderCatalogSnapshot extends Equatable {
  ProviderCatalogSnapshot({
    Iterable<ProviderDescriptor> providers = const [],
    Iterable<String> sources = const [],
    this.availability = CapabilityAvailability.available,
  }) : providers = List.unmodifiable(providers),
       sources = List.unmodifiable(sources);

  final List<ProviderDescriptor> providers;
  final List<String> sources;
  final CapabilityAvailability availability;

  @override
  List<Object?> get props => [providers, sources, availability];
}

/// Discovers providers without depending on an application repository.
abstract interface class ProviderCatalogSource implements AgentCapability {
  Future<ProviderCatalogSnapshot> load(ProviderCatalogRequest request);
}

/// One model exposed by an agent provider.
final class ModelDescriptor extends Equatable {
  const ModelDescriptor({required this.id, required this.name})
    : assert(id.length > 0),
      assert(name.length > 0);

  final String id;
  final String name;

  @override
  List<Object?> get props => [id, name];
}

/// Typed model discovery for a provider. An empty model list is a successful,
/// available result and does not imply that the capability is unsupported.
abstract interface class ModelCatalog implements AgentCapability {
  Future<List<ModelDescriptor>> models(ProviderDescriptor provider);
}

/// Host inputs required to load or save an agent-owned provider document.
final class ProviderPersistenceContext {
  const ProviderPersistenceContext({
    required this.fs,
    required this.relativePath,
    required this.codec,
  }) : assert(relativePath.length > 0);

  final AgentWritableFileSystem fs;
  final String relativePath;
  final ProviderConfigCodec codec;
}

/// Agent-owned provider persistence. Implementations use the injected
/// filesystem and codec rather than host globals or shared repositories.
abstract interface class ProviderPersistence implements AgentCapability {
  Future<List<ProviderDescriptor>> load(ProviderPersistenceContext context);

  Future<void> save(
    ProviderPersistenceContext context,
    List<ProviderDescriptor> providers,
  );
}
