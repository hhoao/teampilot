import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'apply_ports.dart';
import 'events/event_ports.dart';
import 'history/history_contracts.dart';
import 'process_starter.dart';
import 'provider/credential_contracts.dart';
import 'runtime_ports.dart';

abstract interface class AgentPlatformServices implements AgentHostServices {
  String get rootIdentity;
  AgentWritableFileSystem get fileSystem;
  ProcessStarter get processStarter;
  AgentRuntimeLogger get logger;
  DateTime Function() get clock;
}

abstract interface class AgentProvisioningServices
    implements AgentHostServices {
  PlanApplier get planApplier;
  ApplyJournalStore get applyJournalStore;
  OptionalPort<RemotePlanEndpoint> get remoteApply;
}

abstract interface class AgentIntegrationServices implements AgentHostServices {
  OptionalPort<CredentialLeaseProvider> get credentialLeases;
}

abstract interface class AgentRuntimeServices implements AgentHostServices {
  RuntimeEventJournal get journal;
  EventPublisher get publisher;
  OptionalPort<HistoryReader> get historyReader;
}
