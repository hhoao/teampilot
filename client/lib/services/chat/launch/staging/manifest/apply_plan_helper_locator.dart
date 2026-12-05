import 'dart:io';

import 'package:flutter/services.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import 'ssh_remote_plan_endpoint.dart';

final class ApplyPlanHelperLocator {
  const ApplyPlanHelperLocator._();

  static const environmentDirectory = 'TEAMPILOT_APPLY_PLAN_HELPER_DIR';
  static const _androidChannel = MethodChannel(
    'com.hhoa.teampilot/apply_plan_helper',
  );

  @visibleForTesting
  static String? debugDirectoryOverride;

  static Future<ApplyPlanHelperBundle?>? _defaultBundle;

  static Future<ApplyPlanHelperBundle?> resolve() {
    final override = debugDirectoryOverride?.trim();
    final environment = Platform.environment[environmentDirectory]?.trim();
    final directory = override ?? environment;
    if (directory != null) return Future.value(_read(directory));
    return _defaultBundle ??= _resolveDefault();
  }

  static Future<ApplyPlanHelperBundle?> _resolveDefault() async {
    if (Platform.isAndroid) return _readAndroidResources();
    final exeDir = File(Platform.resolvedExecutable).parent;
    for (final directory in _desktopHelperDirectories(exeDir)) {
      final bundle = _read(directory);
      if (bundle != null) return bundle;
    }
    return null;
  }

  /// Where the Linux helpers may sit beside the app.
  ///
  /// Linux and Windows install them next to the executable. macOS keeps them in
  /// `Contents/Resources/apply_plan_helper`: an unsigned ELF under
  /// `Contents/MacOS` is treated as a nested code object and fails codesign.
  static Iterable<String> _desktopHelperDirectories(Directory exeDir) sync* {
    yield exeDir.path;
    if (Platform.isMacOS) {
      yield p.normalize(
        p.join(exeDir.path, '..', 'Resources', 'apply_plan_helper'),
      );
    }
  }

  static Future<ApplyPlanHelperBundle?> _readAndroidResources() async {
    final x64 = await _readAndroidResource('apply_plan_helper_linux_x64');
    final arm64 = await _readAndroidResource('apply_plan_helper_linux_arm64');
    final arm = await _readAndroidResource('apply_plan_helper_linux_arm');
    if (x64 == null || arm64 == null || arm == null) return null;
    return ApplyPlanHelperBundle(
      linuxX64: x64,
      linuxArm64: arm64,
      linuxArm: arm,
    );
  }

  static Future<Uint8List?> _readAndroidResource(String name) =>
      _androidChannel.invokeMethod<Uint8List>('read', {'name': name});

  static ApplyPlanHelperBundle? _read(String directory) {
    final x64 = File('$directory/apply_plan_helper_linux_x64');
    final arm64 = File('$directory/apply_plan_helper_linux_arm64');
    final arm = File('$directory/apply_plan_helper_linux_arm');
    if (!x64.existsSync() || !arm64.existsSync() || !arm.existsSync()) {
      return null;
    }
    return ApplyPlanHelperBundle(
      linuxX64: x64.readAsBytesSync(),
      linuxArm64: arm64.readAsBytesSync(),
      linuxArm: arm.readAsBytesSync(),
    );
  }
}
