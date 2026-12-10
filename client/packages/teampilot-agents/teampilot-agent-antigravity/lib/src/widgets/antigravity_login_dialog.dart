import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_alacritty/flutter_alacritty.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../provider/acp_login_controller.dart';
import '../provider/acp_token_seed.dart';

/// Runs `agy models` in the login environment; true when it exits 0.
typedef AntigravityModelsProbe =
    Future<bool> Function({
      required String executable,
      required Map<String, String> environment,
      required String workingDirectory,
    });

Future<bool> runAgyModelsProbe({
  required String executable,
  required Map<String, String> environment,
  required String workingDirectory,
}) async {
  final result = await Process.run(
    executable,
    const ['models'],
    environment: environment,
    workingDirectory: workingDirectory,
    runInShell: Platform.isWindows,
  ).timeout(const Duration(seconds: 60));
  return result.exitCode == 0;
}

/// Copy shown by the Antigravity sign-in dialog (local and remote).
class AntigravityLoginLabels {
  const AntigravityLoginLabels({
    required this.title,
    required this.intro,
    required this.acpIntro,
    required this.starting,
    required this.waiting,
    required this.browserPrompt,
    required this.openBrowser,
    required this.copyLink,
    required this.linkCopied,
    required this.adapterMissing,
    required this.failed,
    required this.exited,
    required this.verifyFailed,
    required this.cancel,
    required this.done,
    required this.retry,
  });

  final String title;
  final String intro;
  final String acpIntro;
  final String starting;
  final String waiting;
  final String browserPrompt;
  final String openBrowser;
  final String copyLink;
  final String linkCopied;
  final String adapterMissing;
  final String Function(String error) failed;
  final String exited;
  final String verifyFailed;
  final String cancel;
  final String done;
  final String retry;
}

/// Opens [uri] in the platform browser. Best effort: the dialog always shows
/// the URL so a failed launcher (snap/sandbox) is not a dead end.
typedef AntigravityBrowserOpener = Future<void> Function(Uri uri);

/// Starts the ACP server process for sign-in (test seam).
typedef AntigravityLoginChannelStarter =
    Future<AcpLoginChannel> Function({
      required String executable,
      required Map<String, String> environment,
      required String workingDirectory,
    });

/// Google sign-in for Antigravity's ACP server.
///
/// The ACP server keeps its own OAuth token (`acp_token.json`), separate from
/// the `agy` CLI's keyring entry. It opens a browser flow on `authenticate` and
/// waits for the loopback redirect; this dialog shows the URL (with copy/open
/// actions) and closes once the adapter confirms the sign-in.
class AntigravityLoginDialog extends StatefulWidget {
  const AntigravityLoginDialog({
    required this.provider,
    required this.storage,
    required this.adapterInstaller,
    required this.labels,
    this.channelStarter = startAntigravityLoginChannel,
    this.openBrowser = openAntigravityLoginUrl,
    super.key,
  });

  final AppProviderConfig provider;
  final AgentHomeStorage storage;
  final AcpAdapterInstaller adapterInstaller;
  final AntigravityLoginLabels labels;
  final AntigravityLoginChannelStarter channelStarter;
  final AntigravityBrowserOpener openBrowser;

  @override
  State<AntigravityLoginDialog> createState() => _AntigravityLoginDialogState();
}

class _AntigravityLoginDialogState extends State<AntigravityLoginDialog> {
  AntigravityAcpLoginController? _controller;
  StreamSubscription<Uri>? _urlSub;
  Uri? _url;
  String? _error;
  var _starting = true;
  var _signingIn = false;
  var _copied = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    final previous = _controller;
    _controller = null;
    if (previous != null) await previous.close();
    await _urlSub?.cancel();
    _urlSub = null;
    if (!mounted) return;
    setState(() {
      _starting = true;
      _signingIn = false;
      _url = null;
      _error = null;
      _copied = false;
    });

    try {
      final adapter =
          (await widget.adapterInstaller.resolveInstalledPath())?.trim() ?? '';
      if (adapter.isEmpty) {
        throw AntigravityAcpLoginException(widget.labels.adapterMissing);
      }
      final fs = widget.storage.fs;
      final pc = fs.pathContext;
      final root = pc.join(
        widget.storage.paths.basePath,
        'cli-login',
        'antigravity',
        _safeSegment(widget.provider.id),
      );
      final home = pc.join(root, 'home');
      final workspace = pc.join(root, 'workspace');
      await fs.ensureDir(home);
      await fs.ensureDir(workspace);

      final channel = await widget.channelStarter(
        executable: adapter,
        environment: {
          ...Platform.environment,
          'HOME': home,
          'USERPROFILE': home,
          'GEMINI_HOME': pc.join(home, '.gemini'),
        },
        workingDirectory: workspace,
      );
      final controller = AntigravityAcpLoginController(channel: channel);
      _controller = controller;
      _urlSub = controller.authUrls.listen((uri) {
        if (!mounted) return;
        setState(() {
          _url = uri;
          _starting = false;
          _copied = false;
        });
      });
      if (!mounted) {
        await controller.close();
        return;
      }
      setState(() {
        _starting = false;
        _signingIn = true;
      });

      await controller.signIn();
      await controller.close();
      final tokenPath = pc.join(
        home,
        '.gemini',
        'antigravity-acp',
        'acp_token.json',
      );
      final token = await fs.stat(tokenPath);
      if (!token.isFile) {
        throw AntigravityAcpLoginException(widget.labels.verifyFailed);
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _signingIn = false;
        _error = '$error';
      });
    }
  }

  Future<void> _copy(Uri uri) async {
    await Clipboard.setData(ClipboardData(text: uri.toString()));
    if (!mounted) return;
    setState(() => _copied = true);
  }

  @override
  void dispose() {
    unawaited(_urlSub?.cancel());
    unawaited(_controller?.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.labels;
    final url = _url;
    return TpDialog(
      maxWidth: 720,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpDialogHeader(title: l10n.title),
          const SizedBox(height: 12),
          Text(l10n.acpIntro, style: TpTextStyles.of(context).mutedSm),
          const SizedBox(height: 16),
          if (_starting) ...[
            const Center(child: CircularProgressIndicator()),
            const SizedBox(height: 12),
            Center(child: Text(l10n.starting)),
          ],
          if (_signingIn && url == null) ...[
            const Center(child: CircularProgressIndicator()),
            const SizedBox(height: 12),
            Center(child: Text(l10n.waiting)),
          ],
          if (url != null) ...[
            Text(l10n.browserPrompt),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: SelectableText(
                url.toString(),
                style: TpTextStyles.of(context).sm,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                TpButton(
                  variant: TpButtonVariant.outline,
                  onPressed: () => unawaited(widget.openBrowser(url)),
                  child: Text(l10n.openBrowser),
                ),
                TpButton(
                  variant: TpButtonVariant.outline,
                  onPressed: () => unawaited(_copy(url)),
                  child: Text(_copied ? l10n.linkCopied : l10n.copyLink),
                ),
              ],
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              l10n.failed(_error!),
              style: const TextStyle(color: Color(0xFFFF7B72)),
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
              if (_error != null)
                TpButton(
                  onPressed: () => unawaited(_start()),
                  child: Text(l10n.retry),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

Future<AcpLoginChannel> startAntigravityLoginChannel({
  required String executable,
  required Map<String, String> environment,
  required String workingDirectory,
}) => ProcessAcpLoginChannel.start(
  executable: executable,
  environment: environment,
  workingDirectory: workingDirectory,
);

Future<void> openAntigravityLoginUrl(Uri uri) async {
  try {
    if (Platform.isMacOS) {
      await Process.run('open', [uri.toString()]);
    } else if (Platform.isWindows) {
      await Process.run('cmd', ['/c', 'start', '', uri.toString()]);
    } else {
      await Process.run('xdg-open', [uri.toString()]);
    }
  } on Object {
    // The URL stays visible for manual copy.
  }
}

String _safeSegment(String id) => antigravityLoginSegment(id);
