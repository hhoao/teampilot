import '../cli/cli_executable_validator.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Pure startup-failure heuristics for PTY stderr/stdout during launch.
abstract final class TerminalStartupFailureDetector {
  static bool looksLikeExecFailure(String text) {
    return text.contains('execvp:') ||
        text.contains('No such file or directory') ||
        text.contains('没有那个文件或目录');
  }

  /// Claude Code (and similar CLIs) print a fatal config/permission error then
  /// exit 1 — often after the first PTY bytes so confirmation already ran.
  static bool looksLikeCliStartupFailure(String text) {
    return text.contains('matches no known tool') ||
        text.contains('cannot be used with root/sudo privileges') ||
        text.contains('Permission deny rule');
  }

  static bool looksLikeGlibcIncompatibility(String text) =>
      LinuxGlibcProbe.looksLikeDynamicLinkerVersionError(text);

  /// Classifies PTY output collected before the process is confirmed running.
  static String? classifyStartupFailure(
    String text, {
    required String executable,
    required String cliName,
    required bool validateLaunch,
  }) {
    if (looksLikeGlibcIncompatibility(text)) {
      return LinuxGlibcProbe.launchFailureMessage();
    }
    if (looksLikeCliStartupFailure(text) || looksLikeExecFailure(text)) {
      return launchFailureMessage(
        executable,
        cliName: cliName,
        validateLaunch: validateLaunch,
      );
    }
    return null;
  }

  static String launchFailureMessage(
    String executable, {
    required String cliName,
    required bool validateLaunch,
  }) {
    if (!validateLaunch) {
      return '[无法启动远端 $cliName: "$executable"。\n'
          '  请检查 SSH Profile 中的远端路径、PATH、工作目录和执行权限。]';
    }
    return execFailureMessage(executable, cliName: cliName);
  }

  static String execFailureMessage(
    String executable, {
    required String cliName,
  }) {
    return CliExecutableValidator.validateLaunch(
          executable: executable,
          workingDirectory: '',
          cliName: cliName,
        ) ??
        '[无法启动 $cliName: 未找到可执行文件 "$executable"。\n'
            '  请在「设置 → 会话」中配置 $cliName CLI 的绝对路径，'
            '或确保其已在 PATH 中（从文件管理器启动 AppImage 时 PATH 可能很短）。]';
  }
}
