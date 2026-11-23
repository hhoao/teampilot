import 'package:flutter/foundation.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

@immutable
sealed class WorkspaceIconPickerResult {
  const WorkspaceIconPickerResult();
}

@immutable
final class WorkspaceIconPickerCancelled extends WorkspaceIconPickerResult {
  const WorkspaceIconPickerCancelled();
}

@immutable
final class WorkspaceIconPickerUploadRequested
    extends WorkspaceIconPickerResult {
  const WorkspaceIconPickerUploadRequested();
}

@immutable
final class WorkspaceIconPickerCommitted extends WorkspaceIconPickerResult {
  const WorkspaceIconPickerCommitted(this.icon);

  final WorkspaceIconRef icon;
}
