import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dartssh2/dartssh2.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart'
    show openAppSettings;
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/ssh_profile_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../repositories/ssh_credential_store.dart';
import '../../repositories/ssh_known_host_repository.dart';
import '../../repositories/ssh_profile_repository.dart';
import '../../services/connect/connect_pair_client.dart';
import '../../services/connect/paired_profile_writer.dart';
import '../../services/connect/pairing_http.dart';
import '../../services/connect/phone_relay_tunnel.dart';
import '../../services/connect/ssh_device_key.dart';
import '../../services/connect/ssh_pairing_offer.dart';
import '../../services/ssh/android_ssh_connect_home.dart';
import '../../services/storage/home_target_controller.dart';
import '../../utils/logging/logger_utils.dart';
import '../../utils/ui/app_keys.dart';

typedef SshDeviceKeyFactory = ({String pem, String openSshPublic}) Function();
typedef RelayPairChannelOpener =
    Future<({InternetAddress address, int port})> Function(SshRelayOffer relay);

Future<void> showAndroidPairSheet(
  BuildContext context, {
  Future<String?> Function()? scanCode,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    isDismissible: false,
    enableDrag: false,
    useSafeArea: true,
    builder: (_) => AndroidPairSheet(scanCode: scanCode),
  );
}

/// Android's first-pair flow: scan or paste a desktop's one-time SSH offer.
class AndroidPairSheet extends StatefulWidget {
  const AndroidPairSheet({
    this.scanCode,
    this.pairClient,
    this.profileWriter,
    this.deviceKeyFactory,
    this.deviceId,
    this.deviceName,
    this.relayTunnelOpener,
    super.key,
  });

  /// Test seam. Production opens [MobileScanner] when this is omitted.
  final Future<String?> Function()? scanCode;
  final ConnectPairClient? pairClient;
  final PairedProfileWriter? profileWriter;
  final SshDeviceKeyFactory? deviceKeyFactory;
  final String? deviceId;
  final String? deviceName;

  /// Test seam for the relay pair channel. Production opens a
  /// [PhoneRelayTunnel] and POSTs the pairing body over loopback.
  final RelayPairChannelOpener? relayTunnelOpener;

  @override
  State<AndroidPairSheet> createState() => _AndroidPairSheetState();
}

class _AndroidPairSheetState extends State<AndroidPairSheet> {
  final _codeController = TextEditingController();
  var _showPaste = false;
  var _pairing = false;
  String? _error;

  @override
  void dispose() {
    unawaited(_defaultTunnel?.close());
    _codeController.dispose();
    super.dispose();
  }

  Future<String?> _scan() async {
    final injected = widget.scanCode;
    if (injected != null) return injected();
    return Navigator.of(context).push<String>(
      MaterialPageRoute<String>(builder: (_) => const _AndroidQrScannerPage()),
    );
  }

  Future<void> _scanAndPair() async {
    final code = await _scan();
    if (code == null || code.trim().isEmpty || !mounted) return;
    await _pair(code);
  }

  Future<void> _pair(String rawCode) async {
    if (_pairing) return;
    final l10n = context.l10n;
    final credentials = context.read<SshCredentialStore>();
    final pairClient = widget.pairClient ?? ConnectPairClient();
    final writer =
        widget.profileWriter ??
        PairedProfileWriter(
          profileRepository: context.read<SshProfileRepository>(),
          credentialStore: credentials,
          knownHostRepository: context.read<SshKnownHostRepository>(),
        );
    final profiles = context.read<SshProfileCubit>();
    final homeTargetController = context.read<HomeTargetController>();
    setState(() {
      _pairing = true;
      _error = null;
    });

    try {
      final offer = SshPairingOffer.decode(rawCode);
      final key = await _loadDeviceKey(credentials);
      final deviceId = widget.deviceId ?? _deviceIdFor(key.openSshPublic);
      final deviceName = widget.deviceName ?? Platform.localHostname;
      final result = await _requestPairing(
        pairClient,
        offer: offer,
        deviceId: deviceId,
        deviceName: deviceName,
        publicKey: key.openSshPublic,
      );
      final profile = await writer.upsert(
        offer: offer,
        result: result,
        devicePem: key.pem,
      );
      final relayGrant = result.relayGrant;
      if (relayGrant != null && relayGrant.isNotEmpty) {
        await credentials.saveRelayGrant(profile.id, relayGrant);
      }

      await profiles.load();
      // Pairing is the Android home-binding entry (A source): bind the freshly
      // paired host as the SSH home through the pure path. Do NOT sync the
      // A-source list into SshConnectionCubit — that map is owned by
      // SshConnectionBinder (B source + current home) and A hosts must never
      // repopulate the B-only status bar. Do NOT call
      // SshConnectionCubit.connect either: once the A-source sync is gone the
      // paired host is not in its profile map (a no-op), and the home-plane
      // switch reconnects the host through its own connect(pid) path.
      unawaited(
        applyAndroidSshConnectHome(
          profileId: profile.id,
          selectHome: homeTargetController.select,
          selectProfile: profiles.selectProfile,
        ),
      );
      if (!mounted) return;
      setState(() => _pairing = false);
      // PopScope blocks pop while _pairing is true; wait one frame after clearing it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.of(context).pop();
      });
    } on PairingHttpException catch (error, stackTrace) {
      AppLogger.instance.w(
        '[connect-pair] pairing request rejected code=${error.code}',
        stackTrace: stackTrace,
      );
      _showError(
        error.code == 'expired' ||
                error.code == 'used' ||
                error.code == 'invalid'
            ? l10n.connect.pairExpired
            : l10n.connect.pairFailed,
      );
    } on SshPairingOfferFormatException catch (error, stackTrace) {
      AppLogger.instance.w(
        '[connect-pair] pairing offer rejected reason=${error.message}',
        stackTrace: stackTrace,
      );
      _showError(
        error.message == 'unsupported offer version'
            ? l10n.connect.pairUpdateApp
            : l10n.connect.pairInvalid,
      );
    } on Object catch (error, stackTrace) {
      AppLogger.instance.w(
        '[connect-pair] pairing failed type=${error.runtimeType}',
        stackTrace: stackTrace,
      );
      _showError(
        error is ConnectPairClientException &&
                (error.code == 'unreachable' || error.code == 'timeout')
            ? l10n.connect.needLanOrRelay
            : l10n.connect.pairFailed,
      );
    } finally {
      if (mounted && _pairing) setState(() => _pairing = false);
    }
  }

  /// Direct LAN POST first; when the desktop is unreachable on LAN but the
  /// offer carries a relay, retry the same POST over the relay pair channel.
  Future<PairingPostResult> _requestPairing(
    ConnectPairClient pairClient, {
    required SshPairingOffer offer,
    required String deviceId,
    required String deviceName,
    required String publicKey,
  }) async {
    final body = {
      'token': offer.pairing.token,
      'deviceId': deviceId,
      'deviceName': deviceName,
      'publicKey': publicKey,
    };
    try {
      return await pairClient.pair(
        offer: offer,
        deviceId: deviceId,
        deviceName: deviceName,
        publicKey: publicKey,
      );
    } on SocketException catch (error, stackTrace) {
      final relay = offer.relay;
      if (relay == null) {
        // No relay configured on the desktop: explain what would help
        // instead of a generic failure.
        throw const ConnectPairClientException('unreachable');
      }
      AppLogger.instance.w(
        '[connect-pair] LAN pairing unreachable; trying relay channel',
        error: error,
        stackTrace: stackTrace,
      );
      final opener = widget.relayTunnelOpener ?? _openDefaultRelayTunnel;
      final target = await opener(relay);
      return pairClient.pairAt(
        url: Uri(
          scheme: 'https',
          host: InternetAddress.loopbackIPv4.address,
          port: target.port,
          path: '/pair',
        ),
        tlsCertSha256: offer.pairing.tlsCertSha256,
        body: body,
      );
    }
  }

  PhoneRelayTunnel? _defaultTunnel;

  Future<({InternetAddress address, int port})> _openDefaultRelayTunnel(
    SshRelayOffer relay,
  ) async {
    await _defaultTunnel?.close();
    final tunnel = PhoneRelayTunnel();
    await tunnel.open(
      relayUrl: Uri.parse(relay.url),
      hostId: relay.hostId,
      channel: 'pair',
      inviteToken: relay.inviteToken,
    );
    _defaultTunnel = tunnel;
    return (address: tunnel.address, port: tunnel.port);
  }

  Future<({String pem, String openSshPublic})> _loadDeviceKey(
    SshCredentialStore credentials,
  ) async {
    final existing = await credentials.loadDevicePrivateKey();
    if (existing != null && existing.trim().isNotEmpty) {
      try {
        return _materialFromPem(existing);
      } on Object catch (error, stackTrace) {
        AppLogger.instance.w(
          '[connect-pair] replacing unusable device key '
          'type=${error.runtimeType}',
          stackTrace: stackTrace,
        );
      }
    }
    final generated = (widget.deviceKeyFactory ?? SshDeviceKey.generate)();
    if (!generated.openSshPublic.startsWith('ssh-ed25519 ')) {
      throw const FormatException('device key must be Ed25519');
    }
    await credentials.saveDevicePrivateKey(generated.pem);
    return generated;
  }

  ({String pem, String openSshPublic}) _materialFromPem(String pem) {
    final pairs = SSHKeyPair.fromPem(pem);
    if (pairs.length != 1 || pairs.single.name != 'ssh-ed25519') {
      throw const FormatException('device key must be one Ed25519 key');
    }
    final pair = pairs.single;
    final encodedPublic = pair.toPublicKey().encode();
    return (
      pem: pem,
      openSshPublic:
          '${pair.name} ${base64.encode(encodedPublic)} teampilot-connect',
    );
  }

  String _deviceIdFor(String openSshPublic) {
    final digest = sha256.convert(utf8.encode(openSshPublic));
    return base64Url
        .encode(digest.bytes.take(12).toList(growable: false))
        .replaceAll('=', '');
  }

  void _showError(String message) {
    if (!mounted) return;
    setState(() => _error = message);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final error = _error;
    return PopScope(
      canPop: !_pairing,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          20,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.connect.pairSheetTitle,
                style: TpTextStyles.of(context).lgBoldSnug,
              ),
              const SizedBox(height: 6),
              Text(
                l10n.connect.pairSheetSubtitle,
                style: TpTextStyles.of(context).mutedSm,
              ),
              const SizedBox(height: 20),
              TpButton(
                key: AppKeys.connectScanQr,
                onPressed: _pairing ? null : _scanAndPair,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.qr_code_scanner, size: 18),
                    const SizedBox(width: 8),
                    Text(_pairing ? l10n.connect.pairing : l10n.connect.scanQr),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              TpButton(
                key: AppKeys.connectPasteCode,
                variant: TpButtonVariant.outline,
                onPressed: _pairing
                    ? null
                    : () => setState(() => _showPaste = !_showPaste),
                child: Text(l10n.connect.pasteCode),
              ),
              if (_showPaste) ...[
                const SizedBox(height: 12),
                TpInput(
                  controller: _codeController,
                  autofocus: true,
                  enabled: !_pairing,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    hintText: l10n.connect.pairCodeHint,
                  ),
                  onSubmitted: _pairing ? null : _pair,
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TpButton(
                    onPressed: _pairing
                        ? null
                        : () => _pair(_codeController.text),
                    child: Text(l10n.connect.pairNow),
                  ),
                ),
              ],
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _AndroidQrScannerPage extends StatefulWidget {
  const _AndroidQrScannerPage();

  @override
  State<_AndroidQrScannerPage> createState() => _AndroidQrScannerPageState();
}

class _AndroidQrScannerPageState extends State<_AndroidQrScannerPage> {
  final _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
  );
  var _finished = false;
  var _torchOn = false;
  var _zoom = 0.0;
  var _pinchZoomBase = 0.0;

  @override
  void dispose() {
    unawaited(_controller.dispose());
    super.dispose();
  }

  static Uint8List? _qrBytes(Barcode barcode) =>
      switch (barcode.rawDecodedBytes) {
        DecodedBarcodeBytes(:final bytes) => bytes,
        DecodedVisionBarcodeBytes(:final bytes) => bytes,
        null => null,
      };

  /// True when [bytes] are the UTF-8 encoding of [value], i.e. the barcode
  /// carries plain text rather than the binary pairing payload.
  static bool _isUtf8Text(Uint8List bytes, String? value) {
    if (value == null) return false;
    final encoded = utf8.encode(value);
    if (encoded.length != bytes.length) return false;
    for (var i = 0; i < bytes.length; i++) {
      if (encoded[i] != bytes[i]) return false;
    }
    return true;
  }

  String? _payload(Barcode barcode) {
    final bytes = _qrBytes(barcode);
    if (bytes != null && bytes.isNotEmpty) {
      // Binary QR: hand off as base64url text with the 'r' prefix so the
      // sheet's String-only seam keeps working.
      if (!_isUtf8Text(bytes, barcode.rawValue)) {
        return 'r${base64Url.encode(bytes).replaceAll('=', '')}';
      }
    }
    final raw = barcode.rawValue?.trim();
    if (raw != null && raw.isNotEmpty) {
      return raw;
    }
    final display = barcode.displayValue?.trim();
    if (display != null && display.isNotEmpty) {
      return display;
    }
    return null;
  }

  void _detected(BarcodeCapture capture) {
    if (_finished) return;
    final value = capture.barcodes
        .map(_payload)
        .whereType<String>()
        .firstOrNull;
    if (value == null) return;
    _finished = true;
    HapticFeedback.mediumImpact();
    Navigator.of(context).pop(value);
  }

  Future<void> _toggleTorch() async {
    try {
      await _controller.toggleTorch();
      if (mounted) setState(() => _torchOn = !_torchOn);
    } on Object {
      // Torch unsupported on this device; keep the toggle unchanged.
    }
  }

  Future<void> _applyZoom(double zoom) async {
    final clamped = zoom.clamp(0.0, 1.0);
    if (clamped == _zoom) return;
    _zoom = clamped;
    try {
      await _controller.setZoomScale(clamped);
    } on Object {
      // Zoom unsupported; keep the local state so pinch stays responsive.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.connect.scanQr)),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final layout = constraints.biggest;
          final windowSize = layout.shortestSide * 0.7;
          final scanWindow = Rect.fromCenter(
            center: layout.center(Offset.zero),
            width: windowSize,
            height: windowSize,
          );
          return Stack(
            children: [
              GestureDetector(
                // Pinch-to-zoom: dense desktop QRs need the camera pulled in.
                behavior: HitTestBehavior.opaque,
                onScaleStart: (_) => _pinchZoomBase = _zoom,
                onScaleUpdate: (details) =>
                    unawaited(_applyZoom(_pinchZoomBase * details.scale)),
                child: MobileScanner(
                  controller: _controller,
                  onDetect: _detected,
                  // Restrict detection to the framed area; full-frame scanning
                  // wastes decode budget on background clutter.
                  scanWindow: scanWindow,
                  errorBuilder: (context, error) =>
                      _ScannerErrorView(error: error),
                ),
              ),
              IgnorePointer(
                child: Center(
                  child: Container(
                    width: windowSize,
                    height: windowSize,
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.white, width: 3),
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
              ),
              SafeArea(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FloatingActionButton.small(
                          onPressed: _toggleTorch,
                          child: Icon(
                            _torchOn ? Icons.flash_off : Icons.flash_on,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 32),
                          child: Text(
                            l10n.connect.scannerHint,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ScannerErrorView extends StatelessWidget {
  const _ScannerErrorView({this.error});

  final MobileScannerException? error;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final denied = error?.errorCode == MobileScannerErrorCode.permissionDenied;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              denied
                  ? l10n.connect.scannerPermissionDenied
                  : l10n.connect.scannerUnavailable,
              textAlign: TextAlign.center,
            ),
            if (denied) ...[
              const SizedBox(height: 16),
              TpButton(
                onPressed: openAppSettings,
                child: Text(l10n.connect.openSettings),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
