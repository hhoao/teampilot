import 'package:equatable/equatable.dart';
import 'package:teampilot_common/agent_id.dart';

/// One installed CLI that has a known newer version.
///
/// Entries are only created when both the installed and latest versions are
/// known, so [installed] is non-null by construction.
class CliUpdateEntry extends Equatable {
  const CliUpdateEntry({
    required this.cli,
    required this.installed,
    required this.latest,
    this.executablePath,
  });

  final AgentId cli;
  final String installed;
  final String latest;
  final String? executablePath;

  @override
  List<Object?> get props => [cli, installed, latest, executablePath];
}
