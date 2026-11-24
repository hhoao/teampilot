import '../agent_capability.dart';
import '../installer/acp_adapter_installer.dart';

abstract interface class AcpSettingsCapability implements AgentCapability {
  bool get usesSeparateAdapter;
  String? get adapterExecutableName;
  AcpAdapterInstaller? get adapterInstaller;
}

final class DefaultAcpSettingsCapability implements AcpSettingsCapability {
  const DefaultAcpSettingsCapability({
    this.usesSeparateAdapter = false,
    this.adapterExecutableName,
    this.adapterInstaller,
  });

  @override
  final bool usesSeparateAdapter;
  @override
  final String? adapterExecutableName;
  @override
  final AcpAdapterInstaller? adapterInstaller;
}
