import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'apply_plan.dart';
import 'launch_intent.dart';
import 'launch_target.dart';
import 'resource_plan.dart';
import 'spawn_plan.dart';

final class ProtocolPlan extends Equatable {
  const ProtocolPlan({required this.protocol, this.resume});

  final AgentProtocol protocol;
  final ResumeRequest? resume;

  @override
  List<Object?> get props => [protocol, resume];
}

final class SecurityPlan extends Equatable {
  const SecurityPlan({required this.policy});

  final LaunchSecurityPolicy policy;

  @override
  List<Object?> get props => [policy];
}

final class LaunchPlan extends Equatable {
  LaunchPlan({
    required this.intent,
    required this.spawn,
    required this.config,
    required this.protocol,
    required this.security,
    Iterable<AgentDiagnostic> diagnostics = const [],
  }) : diagnostics = List.unmodifiable(diagnostics),
       digest = PlanCanonicalCodec.digest(
         _payload(
           intent: intent,
           spawn: spawn,
           config: config,
           protocol: protocol,
           security: security,
           diagnostics: diagnostics,
         ),
       );

  final LaunchIntent intent;
  final SpawnPlan spawn;
  final ConfigPlan config;
  final ProtocolPlan protocol;
  final SecurityPlan security;
  final List<AgentDiagnostic> diagnostics;
  final String digest;

  Map<String, Object?> toJson() => _payload(
    intent: intent,
    spawn: spawn,
    config: config,
    protocol: protocol,
    security: security,
    diagnostics: diagnostics,
  );

  static Map<String, Object?> _payload({
    required LaunchIntent intent,
    required SpawnPlan spawn,
    required ConfigPlan config,
    required ProtocolPlan protocol,
    required SecurityPlan security,
    required Iterable<AgentDiagnostic> diagnostics,
  }) => {
    'agentId': intent.agentId.value,
    'seat': {
      'sessionId': intent.seat.sessionId,
      'memberId': intent.seat.memberId,
    },
    'target': {
      'id': intent.target.id,
      'kind': intent.target.kind.name,
      'path': intent.target.path,
      'profileId': intent.target.profileId,
      'executable': intent.target.executable,
      'configDirectory': intent.target.configDirectory,
      'pathStyle': intent.target.pathStyle.name,
      'environment': intent.target.environment,
    },
    'launch': {
      'protocol': intent.protocol.name,
      'transport': intent.transport.name,
      'provider': intent.provider.id,
      'providerOptions': intent.provider.options,
      'model': intent.model.id,
      'modelProvider': intent.model.providerId,
      'security': intent.security.policy.name,
      'resume': intent.resume?.nativeSession.value,
      'resources': [
        for (final request in intent.resources)
          {
            'id': request.id,
            'kind': request.kind.name,
            'payload': request.payload,
          },
      ],
    },
    'spawn': {
      'executable': spawn.executable,
      'arguments': spawn.arguments,
      'environment': spawn.environment,
      'workingDirectory': spawn.workingDirectory,
      'channel': {
        'pty': spawn.channelRequirements.requiresPty,
        'input': spawn.channelRequirements.supportsInput,
        'output': spawn.channelRequirements.supportsOutput,
        'error': spawn.channelRequirements.supportsError,
      },
    },
    'config': {
      'operations': [
        for (final operation in config.operations)
          ConfigOperationCodec.toJson(operation),
      ],
      'blobs': [
        for (final blob in config.blobs)
          {'digest': blob.digest, 'bytes': base64Encode(blob.bytes)},
      ],
      if (config is ApplyPlan) 'apply': config.toJson(),
    },
    'protocolPlan': {
      'protocol': protocol.protocol.name,
      'resume': protocol.resume?.nativeSession.value,
    },
    'securityPlan': security.policy.name,
    'diagnostics': [
      for (final diagnostic in diagnostics)
        {
          'code': diagnostic.code,
          'message': diagnostic.message,
          'severity': diagnostic.severity.name,
        },
    ],
  };

  @override
  List<Object?> get props => [
    intent,
    spawn,
    config,
    protocol,
    security,
    diagnostics,
    digest,
  ];
}
