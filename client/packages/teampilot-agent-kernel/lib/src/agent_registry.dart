import 'package:collection/collection.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'agent_build_context.dart';
import 'agent_capability.dart';
import 'agent_definition.dart';
import 'agent_descriptor.dart';
import 'agent_error.dart';
import 'capability_spec.dart';

const _setEquality = SetEquality<Object?>();

/// Immutable snapshot of agent definitions and capabilities.
final class AgentRegistry {
  AgentRegistry._({
    required Map<AgentId, AgentDefinition> definitions,
    required Map<AgentId, List<AgentCapability>> capabilities,
    required this.defaultId,
  }) : _definitions = definitions,
       _capabilities = capabilities;

  factory AgentRegistry.fromDescriptors(
    Iterable<AgentDescriptor> descriptors, {
    required AgentBuildContext context,
    AgentId? defaultId,
  }) {
    final descriptorList = List<AgentDescriptor>.unmodifiable(descriptors);
    for (final descriptor in descriptorList) {
      for (final port in descriptor.manifest.requiredPorts) {
        if (!context.services.supports(port)) {
          throw AgentConfigurationException(
            '${descriptor.id.value}: required host port $port is not available',
          );
        }
      }
    }
    final definitions = [
      for (final descriptor in descriptorList)
        descriptor.createDefinition(context),
    ];
    for (var i = 0; i < descriptorList.length; i++) {
      _validateDescriptorPair(descriptorList[i], definitions[i]);
    }
    return AgentRegistry._build(definitions, defaultId: defaultId);
  }

  factory AgentRegistry.fromDefinitions(
    Iterable<AgentDefinition> definitions, {
    AgentId? defaultId,
  }) => AgentRegistry._build(definitions, defaultId: defaultId);

  factory AgentRegistry._build(
    Iterable<AgentDefinition> definitions, {
    AgentId? defaultId,
  }) {
    final definitionsById = <AgentId, AgentDefinition>{};
    final capabilitiesById = <AgentId, List<AgentCapability>>{};

    for (final definition in definitions) {
      final existing = definitionsById[definition.id];
      if (existing != null) {
        throw AgentConfigurationException(
          'Duplicate AgentId ${definition.id.value}: '
          '${existing.runtimeType} and ${definition.runtimeType}',
        );
      }
      final capabilities = List<AgentCapability>.unmodifiable(
        definition.capabilities,
      );
      _validateCapabilities(definition, capabilities);
      definitionsById[definition.id] = definition;
      capabilitiesById[definition.id] = capabilities;
    }

    if (defaultId != null && !definitionsById.containsKey(defaultId)) {
      throw AgentConfigurationException(
        'default AgentId ${defaultId.value} is not registered',
      );
    }

    return AgentRegistry._(
      definitions: Map.unmodifiable(definitionsById),
      capabilities: Map.unmodifiable(capabilitiesById),
      defaultId: defaultId,
    );
  }

  final Map<AgentId, AgentDefinition> _definitions;
  final Map<AgentId, List<AgentCapability>> _capabilities;
  final AgentId? defaultId;

  AgentDefinition? tryGet(AgentId id) => _definitions[id];

  AgentDefinition require(AgentId id) {
    final definition = tryGet(id);
    if (definition == null) {
      throw UnknownAgentException(id, _definitions.keys);
    }
    return definition;
  }

  T? capability<T extends AgentCapability>(AgentId id) {
    for (final capability in _capabilities[id] ?? const <AgentCapability>[]) {
      if (capability is T) return capability;
    }
    return null;
  }

  Iterable<T> capabilitiesOf<T extends AgentCapability>(AgentId id) =>
      (_capabilities[id] ?? const <AgentCapability>[]).whereType<T>();

  Iterable<AgentDefinition> withCapability<T extends AgentCapability>() =>
      _capabilities.entries
          .where((entry) => entry.value.any((capability) => capability is T))
          .map((entry) => _definitions[entry.key]!);

  Iterable<AgentDefinition> get all => _definitions.values;

  Iterable<AgentDefinition> get launchable => all.where(
    (definition) => definition.manifest.compatibleLaunches.isNotEmpty,
  );

  static void _validateDescriptorPair(
    AgentDescriptor descriptor,
    AgentDefinition definition,
  ) {
    if (descriptor.id != definition.id) {
      throw AgentConfigurationException(
        'descriptor/definition id mismatch: '
        '${descriptor.id.value} != ${definition.id.value}',
      );
    }
    if (descriptor.manifest != definition.manifest) {
      throw AgentConfigurationException(
        'descriptor/definition manifest mismatch for ${descriptor.id.value}',
      );
    }
  }

  static void _validateCapabilities(
    AgentDefinition definition,
    List<AgentCapability> capabilities,
  ) {
    final id = definition.id.value;
    for (final spec in definition.manifest.capabilities) {
      final matches = capabilities
          .where(spec.key.matches)
          .toList(growable: false);
      switch (spec.cardinality) {
        case CapabilityCardinality.optional:
          if (matches.length > 1) {
            throw AgentConfigurationException(
              '$id: optional capability ${spec.key.runtimeType} has '
              '${matches.length} implementations; expected at most one',
            );
          }
        case CapabilityCardinality.exactlyOne:
          if (matches.length != 1) {
            throw AgentConfigurationException(
              '$id: capability ${spec.key.runtimeType} has '
              '${matches.length} implementations; expected exactly one',
            );
          }
        case CapabilityCardinality.orderedMany:
          break;
      }
    }

    final protocols = capabilities
        .whereType<ProtocolCapability>()
        .map((capability) => capability.protocol)
        .toList();
    final transports = capabilities.whereType<TransportCapability>().toList();
    final launches = definition.manifest.compatibleLaunches;

    if (launches.isEmpty) {
      if (protocols.isNotEmpty || transports.isNotEmpty) {
        throw AgentConfigurationException(
          '$id: non-launchable manifest must not declare protocol/transport '
          'capabilities',
        );
      }
      return;
    }

    if (protocols.length != protocols.toSet().length) {
      throw AgentConfigurationException(
        '$id: duplicate protocol capabilities $protocols',
      );
    }
    if (!_setEquality.equals(
      protocols.toSet(),
      definition.manifest.supportedProtocols,
    )) {
      throw AgentConfigurationException(
        '$id: protocol capabilities $protocols do not match manifest '
        '${definition.manifest.supportedProtocols}',
      );
    }
    if (transports.length != 1) {
      throw AgentConfigurationException(
        '$id: transport capability count is ${transports.length}; '
        'expected exactly one',
      );
    }
    if (!_setEquality.equals(transports.single.supportedLaunches, launches)) {
      throw AgentConfigurationException(
        '$id: transport launches ${transports.single.supportedLaunches} '
        'do not match manifest $launches',
      );
    }
  }
}
