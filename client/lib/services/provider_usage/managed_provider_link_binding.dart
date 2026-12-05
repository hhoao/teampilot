import 'package:teampilot/models/agent_identity.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:flutter/foundation.dart';

import '../../models/managed_provider.dart';

/// Parsed `provider:<cli>:<providerId>` managed-provider credential source.
///
/// Ids may contain any non-colon characters (provider ids are user slugs);
/// everything after the second colon is the id.
@immutable
class ManagedProviderLinkSource {
  const ManagedProviderLinkSource({
    required this.cli,
    required this.providerId,
  });

  final AgentId cli;
  final String providerId;

  String get value => managedProviderLinkSourceValue(cli, providerId);

  @override
  bool operator ==(Object other) =>
      other is ManagedProviderLinkSource &&
      other.cli == cli &&
      other.providerId == providerId;

  @override
  int get hashCode => Object.hash(cli, providerId);
}

String managedProviderLinkSourceValue(AgentId cli, String providerId) =>
    'provider:${cli.value}:$providerId';

ManagedProviderLinkSource? managedProviderLinkSourceOf(String source) {
  final trimmed = source.trim();
  if (!trimmed.startsWith('provider:')) return null;
  final rest = trimmed.substring('provider:'.length);
  final firstColon = rest.indexOf(':');
  if (firstColon <= 0) return null;
  final cli = tryDecodeAgentId(rest.substring(0, firstColon));
  final providerId = rest.substring(firstColon + 1);
  if (cli == null || providerId.isEmpty) return null;
  return ManagedProviderLinkSource(cli: cli, providerId: providerId);
}

bool isManagedProviderLinkedToProvider(ManagedProvider provider) =>
    managedProviderLinkSourceOf(provider.endpointConfig.credentialSource) !=
    null;
