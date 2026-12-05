import 'package:equatable/equatable.dart';

final class ChannelRequirements extends Equatable {
  const ChannelRequirements({
    required this.requiresPty,
    required this.supportsInput,
    required this.supportsOutput,
    required this.supportsError,
  });

  final bool requiresPty;
  final bool supportsInput;
  final bool supportsOutput;
  final bool supportsError;

  @override
  List<Object?> get props => [
    requiresPty,
    supportsInput,
    supportsOutput,
    supportsError,
  ];
}

final class SpawnPlan extends Equatable {
  SpawnPlan({
    required this.executable,
    required List<String> arguments,
    required Map<String, String> environment,
    required this.workingDirectory,
    required this.channelRequirements,
  }) : arguments = List.unmodifiable(arguments),
       environment = Map<String, String>.unmodifiable(environment);

  final String executable;
  final List<String> arguments;
  final Map<String, String> environment;
  final String workingDirectory;
  final ChannelRequirements channelRequirements;

  @override
  List<Object?> get props => [
    executable,
    arguments,
    environment,
    workingDirectory,
    channelRequirements,
  ];
}
