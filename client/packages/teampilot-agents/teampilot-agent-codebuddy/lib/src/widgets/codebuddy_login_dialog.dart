import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_alacritty/flutter_alacritty.dart';
import 'package:shared_ui/shared_ui.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../provider/codebuddy_auth_store.dart';

/// Bundle switches the *host* CodeBuddy / WorkBuddy process sets to force its
/// own headless build. TeamPilot is often launched from that environment (the
/// CodeBuddy IDE / CLI), and the login terminal inherits the whole process
/// env; with either switch set the CLI refuses the interactive TUI and exits
/// immediately with "Interactive mode is unavailable ...".
const codebuddyForcedHeadlessEnvKeys = <String>{
  'CODEBUDDY_FORCE_HEADLESS_BUNDLE',
  'CODEBUDDY_FORCE_LITE_WB_BUNDLE',
};

/// Environment for the embedded login TUI: the host process env minus the
/// forced-headless bundle switches, plus the isolated `HOME` /
/// `CODEBUDDY_CONFIG_DIR` owned by [CodebuddyAuthStore].
Map<String, String> codebuddyLoginEnvironment({
  required String home,
  required String configDir,
  Map<String, String>? baseEnvironment,
  bool? isWindows,
}) {
  final environment = Map<String, String>.of(
    baseEnvironment ?? Platform.environment,
  );
  environment.removeWhere(
    (key, _) => codebuddyForcedHeadlessEnvKeys.contains(key.toUpperCase()),
  );
  environment['HOME'] = home;
  if (isWindows ?? Platform.isWindows) {
    environment['USERPROFILE'] = home;
  }
  environment['CODEBUDDY_CONFIG_DIR'] = configDir;
  environment['TERM'] = 'xterm-256color';
  environment['COLORTERM'] = 'truecolor';
  return environment;
}

/// Embedded interactive `codebuddy` terminal used to sign in / switch account.
///
/// The CLI has no `auth login` subcommand; the only login surface is the TUI
/// (login-method picker, then `/login` for account switching). This dialog
/// starts the CLI with a **per-provider isolated `HOME`** so credentials land in
/// TeamPilot's provider store instead of the user's global CodeBuddy login.
/// "/login" is auto-typed only when the composer is showing (an already
/// signed-in home); a startup login picker is left to the user. "Done" reports
/// success back to the provider action bar, which copies the token into the
/// provider store.
class CodebuddyLoginLabels {
  const CodebuddyLoginLabels({
    required this.title,
    required this.intro,
    required this.starting,
    required this.failed,
    required this.exited,
    required this.cancel,
    required this.sendLogin,
    required this.done,
    required this.retry,
  });

  final String title;
  final String intro;
  final String starting;
  final String Function(String error) failed;
  final String exited;
  final String cancel;
  final String sendLogin;
  final String done;
  final String retry;
}

class CodebuddyLoginDialog extends StatefulWidget {
  const CodebuddyLoginDialog({
    required this.executable,
    required this.store,
    required this.providerId,
    required this.starter,
    required this.labels,
    this.arguments = const [],
    super.key,
  });

  final String executable;
  final CodebuddyAuthStore store;
  final String providerId;
  final AgentTransportStarter starter;
  final CodebuddyLoginLabels labels;
  final List<String> arguments;

  @override
  State<CodebuddyLoginDialog> createState() => _CodebuddyLoginDialogState();
}

class _CodebuddyLoginDialogState extends State<CodebuddyLoginDialog> {
  static const _selectionDelay = Duration(milliseconds: 700);
  static const _submitDelay = Duration(milliseconds: 900);

  late final TerminalEngine _engine;
  AgentTerminalTransport? _transport;
  StreamSubscription<Uint8List>? _outputSub;
  StreamSubscription<Uint8List>? _engineSub;
  final _timers = <Timer>[];
  final _recentOutput = StringBuffer();
  var _loginSent = false;
  String? _error;
  var _starting = true;
  var _exited = false;

  @override
  void initState() {
    super.initState();
    _engine = TerminalEngine(config: TerminalConfig.defaults());
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      await widget.store.ensureLoginWorkspace(widget.providerId);
      final home = widget.store.loginHome(widget.providerId);
      final configDir = widget.store.loginConfigDir(widget.providerId);
      final workingDirectory = widget.store.loginWorkspace(widget.providerId);
      final transport = await widget.starter(
        widget.executable,
        arguments: widget.arguments,
        workingDirectory: workingDirectory,
        columns: 100,
        rows: 30,
        environment: codebuddyLoginEnvironment(
          home: home,
          configDir: configDir,
        ),
      );
      if (!mounted) {
        transport.close();
        return;
      }
      _transport = transport;
      _outputSub = transport.output.listen(_onOutput);
      _engineSub = _engine.output.listen(transport.write);
      _engine.onPtyResize = (columns, rows) => transport.resize(rows, columns);
      unawaited(
        transport.done.then((_) {
          if (mounted) setState(() => _exited = true);
        }),
      );
      setState(() => _starting = false);
      _scheduleAutoLogin();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error = '$error';
      });
    }
  }

  void _onOutput(Uint8List data) {
    _engine.feed(data);
    if (_recentOutput.length > 16000) _recentOutput.clear();
    _recentOutput.write(utf8.decode(data, allowMalformed: true));
  }

  /// Auto-types `/login` only once the TUI shows its composer. A fresh login
  /// prompt (no composer) must be driven by the user instead — sending Enter
  /// there would pick a login method blindly.
  void _scheduleAutoLogin() {
    _timers.add(
      Timer.periodic(const Duration(milliseconds: 800), (timer) {
        if (_loginSent) {
          timer.cancel();
          return;
        }
        // A logged-out CLI already shows its login-method picker; pressing
        // Enter there would pick an account type blindly. Leave it to the
        // user and skip /login entirely.
        if (_looksLikeLoginPicker()) {
          timer.cancel();
          return;
        }
        if (_looksLikeComposer()) {
          timer.cancel();
          _sendLogin();
        } else if (timer.tick >= 12) {
          // ~10s: leave it to the user (the toolbar button stays available).
          timer.cancel();
        }
      }),
    );
  }

  bool _looksLikeLoginPicker() {
    final text = _recentOutput.toString();
    return text.contains('Select login method') ||
        text.contains('Log in via') ||
        text.contains('选择登录方式');
  }

  bool _looksLikeComposer() {
    final text = _recentOutput.toString();
    return text.contains('Tips for getting started') ||
        text.contains('Recent activity') ||
        text.contains('? for shortcuts');
  }

  void _sendLogin({bool force = false}) {
    if ((_loginSent && !force) || _transport == null || _exited) return;
    _loginSent = true;
    _write('/login');
    // First Enter opens the slash-command menu entry, second runs it.
    _timers.add(Timer(_selectionDelay, () => _write('\r')));
    _timers.add(Timer(_submitDelay, () => _write('\r')));
  }

  void _write(String text) {
    final transport = _transport;
    if (transport == null || _exited) return;
    transport.write(Uint8List.fromList(utf8.encode(text)));
  }

  @override
  void dispose() {
    for (final timer in _timers) {
      timer.cancel();
    }
    _outputSub?.cancel();
    _engineSub?.cancel();
    _engine.onPtyResize = null;
    _transport?.close();
    _engine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.labels;
    final terminalHeight = (MediaQuery.sizeOf(context).height * 0.55).clamp(
      260.0,
      520.0,
    );
    return TpDialog(
      maxWidth: 960,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpDialogHeader(title: l10n.title),
          const SizedBox(height: 12),
          Text(
            l10n.intro,
            style: TpTextStyles.of(context).mutedSm,
          ),
          const SizedBox(height: 12),
          Container(
            height: terminalHeight,
            decoration: BoxDecoration(
              color: const Color(0xFF101014),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0x33FFFFFF)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                Positioned.fill(
                  child: TerminalView(
                    _engine,
                    theme: TerminalTheme.defaults,
                    textStyle: TerminalStyle.defaults(),
                    preferGpuSurface: false,
                    autofocus: true,
                    padding: const EdgeInsets.all(8),
                    onPtyResize: (columns, rows) {
                      if (columns < kMinTerminalColumns ||
                          rows < kMinTerminalRows) {
                        return;
                      }
                      _transport?.resize(rows, columns);
                    },
                  ),
                ),
                if (_starting)
                  Center(
                    child: Text(
                      l10n.starting,
                      style: const TextStyle(color: Color(0xFFDDDDDD)),
                    ),
                  ),
                if (_error != null)
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 12,
                    child: Text(
                      l10n.failed(_error!),
                      style: const TextStyle(color: Color(0xFFFF7B72)),
                    ),
                  ),
              ],
            ),
          ),
          if (_exited) ...[
            const SizedBox(height: 8),
            Text(
              l10n.exited,
              style: TpTextStyles.of(context).mutedSm,
            ),
          ],
          const SizedBox(height: 16),
          TpDialogActions(
            children: [
              TpButton(
                variant: TpButtonVariant.outline,
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(l10n.cancel),
              ),
              TpButton(
                variant: TpButtonVariant.outline,
                onPressed: _exited ? null : () => _sendLogin(force: true),
                child: Text(l10n.sendLogin),
              ),
              TpButton(
                onPressed: _exited
                    ? null
                    : () => Navigator.of(context).pop(true),
                child: Text(l10n.done),
              ),
              if (_error != null)
                TpButton(
                  variant: TpButtonVariant.outline,
                  onPressed: () {
                    setState(() {
                      _error = null;
                      _starting = true;
                    });
                    unawaited(_start());
                  },
                  child: Text(l10n.retry),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
