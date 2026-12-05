import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'acp_adapter_installer.dart';

final class DoubaoAcpSettings implements AcpSettingsCapability {
  const DoubaoAcpSettings({
    this.installer = const DoubaoAcpAdapterInstaller(),
  });

  final AcpAdapterInstaller? installer;

  @override
  bool get usesSeparateAdapter => true;

  @override
  String? get adapterExecutableName => DoubaoAcpAdapterInstaller.executable;

  @override
  AcpAdapterInstaller? get adapterInstaller => installer;
}
