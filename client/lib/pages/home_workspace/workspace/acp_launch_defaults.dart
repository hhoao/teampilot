import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../cubits/session_preferences_cubit.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';

export '../../../services/chat/launch/session/member_acp_stamp.dart'
    show resolveMemberBindingAcp, shouldAttachMemberAcp, stampMemberAcp;

bool readAcpDefault(BuildContext context, AgentId? cli) {
  if (cli == null) return false;
  try {
    return context
        .read<SessionPreferencesCubit>()
        .state
        .preferences
        .acpDefaultFor(cli);
  } on ProviderNotFoundException {
    return AgentCatalogScope.of(
      context,
    ).supportsProtocol(cli, AgentProtocol.acp);
  }
}

LaunchSecurityPolicy readAcpPermissionDefault(BuildContext context) {
  try {
    return context
        .read<SessionPreferencesCubit>()
        .state
        .preferences
        .acpPermissionDefault;
  } on ProviderNotFoundException {
    return LaunchSecurityPolicy.fullAccess;
  }
}

/// Same default as [readAcpPermissionDefault], subscribed so compose rebuilds.
LaunchSecurityPolicy watchAcpPermissionDefault(BuildContext context) {
  try {
    return context.select<SessionPreferencesCubit, LaunchSecurityPolicy>(
      (cubit) => cubit.state.preferences.acpPermissionDefault,
    );
  } on ProviderNotFoundException {
    return LaunchSecurityPolicy.fullAccess;
  }
}
