import 'package:flutter/widgets.dart';

import '../agent_capability.dart';
import '../agent_host_environment.dart';
import '../agent_ports.dart';

/// Localized inputs supplied by the host to a package-owned preset field.
@immutable
class MemberAgentPresetFieldProps {
  const MemberAgentPresetFieldProps({
    required this.agent,
    required this.userAgentIds,
    required this.onAgentChanged,
    required this.selectHintText,
    required this.agentTypeHintText,
    required this.customIdHintText,
    required this.noneLabel,
    required this.customLabel,
    this.customAgentController,
    this.fieldKeyPrefix = 'member',
  });

  final String agent;
  final List<String> userAgentIds;
  final ValueChanged<String> onAgentChanged;
  final TextEditingController? customAgentController;
  final String fieldKeyPrefix;
  final String selectHintText;
  final String agentTypeHintText;
  final String customIdHintText;
  final String noneLabel;
  final String customLabel;
}

/// Package-owned member agent-preset subtitle and field renderer.
abstract interface class MemberAgentPresetCapability
    implements AgentCapability {
  /// Full app translation key for the field subtitle.
  String get subtitleKey;

  String? get agentTypeHintKey;

  Widget buildField(MemberAgentPresetFieldProps props);

  /// Package-owned user preset candidates, when the CLI supports them.
  Future<List<String>> loadUserAgentIds({
    required AgentHomeStorage storage,
    required AgentHostEnvironment environment,
  });
}
