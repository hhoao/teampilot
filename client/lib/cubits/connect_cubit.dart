import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../services/connect/connect_agent.dart';
import '../services/connect/connect_backend_host.dart';
import '../services/connect/connect_settings_store.dart';
import '../services/connect/connect_ssh_backend.dart';
import '../services/connect/paired_device_store.dart';
import '../services/connect/ssh_pairing_offer.dart';

enum ConnectSystemSshdHint { none, linux, macos }

typedef ConnectAgentStartQrSession =
    Future<void> Function({
      required String advertiseAddress,
      required String username,
      required String displayName,
      required String appDataRoot,
    });
typedef ConnectAgentEnableRelay =
    Future<void> Function({
      required String appDataRoot,
      required ConnectRelayRegistration registration,
    });
typedef ConnectNetworkAddressLookup =
    Future<List<ConnectNetworkAddress>> Function();

class ConnectAgentController {
  const ConnectAgentController({
    required SshPairingOffer? Function() currentOffer,
    required ConnectAgentStartQrSession startQrSession,
    required Future<void> Function() stopQrSession,
    required Future<void> Function() regenerateQr,
    required Future<void> Function(List<SshReachabilityEndpoint>)
    updateExtraEndpoints,
    ConnectAgentEnableRelay? enableRelay,
    Future<void> Function()? disableRelay,
    Future<void> Function(ConnectSshBackend)? replaceSshBackend,
  }) : _currentOffer = currentOffer,
       _startQrSession = startQrSession,
       _stopQrSession = stopQrSession,
       _regenerateQr = regenerateQr,
       _updateExtraEndpoints = updateExtraEndpoints,
       _enableRelay = enableRelay,
       _disableRelay = disableRelay,
       _replaceSshBackend = replaceSshBackend;

  factory ConnectAgentController.fromAgent(ConnectAgent agent) {
    return ConnectAgentController(
      currentOffer: () => agent.currentOffer,
      startQrSession: agent.startQrSession,
      stopQrSession: agent.stopQrSession,
      regenerateQr: agent.regenerateQr,
      updateExtraEndpoints: agent.updateExtraEndpoints,
      enableRelay: agent.enableRelay,
      disableRelay: agent.disableRelay,
      replaceSshBackend: agent.replaceSshBackend,
    );
  }

  final SshPairingOffer? Function() _currentOffer;
  final ConnectAgentStartQrSession _startQrSession;
  final Future<void> Function() _stopQrSession;
  final Future<void> Function() _regenerateQr;
  final Future<void> Function(List<SshReachabilityEndpoint>)
  _updateExtraEndpoints;
  final ConnectAgentEnableRelay? _enableRelay;
  final Future<void> Function()? _disableRelay;
  final Future<void> Function(ConnectSshBackend)? _replaceSshBackend;

  bool get supportsRelay => _enableRelay != null && _disableRelay != null;

  SshPairingOffer? get currentOffer => _currentOffer();

  Future<void> startQrSession({
    required String advertiseAddress,
    required String username,
    required String displayName,
    required String appDataRoot,
  }) => _startQrSession(
    advertiseAddress: advertiseAddress,
    username: username,
    displayName: displayName,
    appDataRoot: appDataRoot,
  );

  Future<void> stopQrSession() => _stopQrSession();

  Future<void> regenerateQr() => _regenerateQr();

  Future<void> enableRelay({
    required String appDataRoot,
    required ConnectRelayRegistration registration,
  }) async {
    final enable = _enableRelay;
    if (enable == null) return;
    await enable(appDataRoot: appDataRoot, registration: registration);
  }

  Future<void> disableRelay() async {
    final disable = _disableRelay;
    if (disable == null) return;
    await disable();
  }

  Future<void> updateExtraEndpoints(
    List<SshReachabilityEndpoint> extraEndpoints,
  ) => _updateExtraEndpoints(extraEndpoints);

  Future<void> replaceSshBackend(ConnectSshBackend backend) async {
    final replace = _replaceSshBackend;
    if (replace == null) return;
    await replace(backend);
  }
}

class ConnectNetworkAddress extends Equatable {
  const ConnectNetworkAddress({
    required this.name,
    required this.address,
    required this.isLoopback,
    required this.isIpv4,
  });

  final String name;
  final String address;
  final bool isLoopback;
  final bool isIpv4;

  String get label => name.isEmpty ? address : '$name · $address';

  @override
  List<Object?> get props => [name, address, isLoopback, isIpv4];
}

class ConnectPairedDevice extends Equatable {
  const ConnectPairedDevice({required this.deviceId, required this.name});

  final String deviceId;
  final String name;

  @override
  List<Object?> get props => [deviceId, name];
}

/// Snapshot of the embedded connection server's reachability state, mirrored
/// from [ConnectSshBackend] for the Connect UI.
///
/// Formerly `SshdPresenceSnapshot` from the deleted system-sshd probe; only
/// the value shape survived the embedded-server migration.
class SshdPresenceSnapshot {
  const SshdPresenceSnapshot({
    required this.listening,
    required this.port,
    required this.fingerprints,
  });

  final bool listening;
  final int port;
  final List<String> fingerprints;
}

const _initialSshd = SshdPresenceSnapshot(
  listening: false,
  port: 22,
  fingerprints: [],
);

class ConnectState extends Equatable {
  const ConnectState({
    this.sshd = _initialSshd,
    this.offer,
    this.networkAddresses = const [],
    this.selectedAddress,
    this.pairedDevices = const [],
    this.extraEndpoints = const [],
    this.relayUrl = '',
    this.sshBackend = ConnectSshBackendKind.embedded,
    this.systemSshdSelectable = false,
    this.systemSshdHint = ConnectSystemSshdHint.none,
    this.rePairNotice = false,
    this.loading = false,
    this.saving = false,
    this.hasError = false,
  });

  final SshdPresenceSnapshot sshd;
  final SshPairingOffer? offer;
  final List<ConnectNetworkAddress> networkAddresses;
  final String? selectedAddress;
  final List<ConnectPairedDevice> pairedDevices;
  final List<SshReachabilityEndpoint> extraEndpoints;
  final String relayUrl;
  final ConnectSshBackendKind sshBackend;
  final bool systemSshdSelectable;
  final ConnectSystemSshdHint systemSshdHint;
  final bool rePairNotice;
  final bool loading;
  final bool saving;
  final bool hasError;

  bool get canPair => sshd.listening && sshd.fingerprints.isNotEmpty;

  ConnectState copyWith({
    SshdPresenceSnapshot? sshd,
    SshPairingOffer? offer,
    bool clearOffer = false,
    List<ConnectNetworkAddress>? networkAddresses,
    String? selectedAddress,
    bool clearSelectedAddress = false,
    List<ConnectPairedDevice>? pairedDevices,
    List<SshReachabilityEndpoint>? extraEndpoints,
    String? relayUrl,
    ConnectSshBackendKind? sshBackend,
    bool? systemSshdSelectable,
    ConnectSystemSshdHint? systemSshdHint,
    bool? rePairNotice,
    bool? loading,
    bool? saving,
    bool? hasError,
  }) {
    return ConnectState(
      sshd: sshd ?? this.sshd,
      offer: clearOffer ? null : offer ?? this.offer,
      networkAddresses: networkAddresses ?? this.networkAddresses,
      selectedAddress: clearSelectedAddress
          ? null
          : selectedAddress ?? this.selectedAddress,
      pairedDevices: pairedDevices ?? this.pairedDevices,
      extraEndpoints: extraEndpoints ?? this.extraEndpoints,
      relayUrl: relayUrl ?? this.relayUrl,
      sshBackend: sshBackend ?? this.sshBackend,
      systemSshdSelectable: systemSshdSelectable ?? this.systemSshdSelectable,
      systemSshdHint: systemSshdHint ?? this.systemSshdHint,
      rePairNotice: rePairNotice ?? this.rePairNotice,
      loading: loading ?? this.loading,
      saving: saving ?? this.saving,
      hasError: hasError ?? this.hasError,
    );
  }

  @override
  List<Object?> get props => [
    sshd.listening,
    sshd.port,
    sshd.fingerprints,
    offer?.encode(),
    networkAddresses,
    selectedAddress,
    pairedDevices,
    extraEndpoints,
    relayUrl,
    sshBackend,
    systemSshdSelectable,
    systemSshdHint,
    rePairNotice,
    loading,
    saving,
    hasError,
  ];
}

class ConnectCubit extends Cubit<ConnectState> {
  ConnectCubit({
    required ConnectAgentController agent,
    required ConnectBackendHost backends,
    ConnectSystemSshdHint systemSshdHint = ConnectSystemSshdHint.none,
    required PairedDeviceStore deviceStore,
    required ConnectSettingsStore settingsStore,
    required ConnectNetworkAddressLookup listNetworkAddresses,
    required String username,
    required String displayName,
    required String appDataRoot,
  }) : _agent = agent,
       _backends = backends,
       _systemSshdHint = systemSshdHint,
       _deviceStore = deviceStore,
       _settingsStore = settingsStore,
       _listNetworkAddresses = listNetworkAddresses,
       _username = username,
       _displayName = displayName,
       _appDataRoot = appDataRoot,
       super(
         ConnectState(
           sshBackend: backends.kind,
           systemSshdSelectable: backends.systemSshdSelectable,
           systemSshdHint: systemSshdHint,
         ),
       );

  final ConnectAgentController _agent;
  final ConnectBackendHost _backends;
  final ConnectSystemSshdHint _systemSshdHint;
  final PairedDeviceStore _deviceStore;
  final ConnectSettingsStore _settingsStore;
  final ConnectNetworkAddressLookup _listNetworkAddresses;
  final String _username;
  final String _displayName;
  final String _appDataRoot;

  bool _qrSessionVisible = false;
  int _operationId = 0;

  Future<void> openQrSession() async {
    if (_qrSessionVisible) return;
    _qrSessionVisible = true;
    await refresh();
  }

  Future<void> refresh() async {
    if (!_qrSessionVisible) return;
    final operationId = ++_operationId;
    emit(state.copyWith(loading: true, hasError: false, clearOffer: true));
    try {
      final sshd = _presenceSnapshot();
      final addresses = (await _listNetworkAddresses())
          .where((address) => address.isIpv4 && !address.isLoopback)
          .toList(growable: false);
      final settings = await _settingsStore.load();
      final devices = await _loadPairedDevices();
      if (!_isCurrent(operationId)) return;

      final selectedAddress =
          addresses.any((address) => address.address == state.selectedAddress)
          ? state.selectedAddress
          : addresses.firstOrNull?.address;
      emit(
        state.copyWith(
          sshd: sshd,
          sshBackend: _backends.kind,
          systemSshdSelectable: _backends.systemSshdSelectable,
          systemSshdHint: _systemSshdHint,
          networkAddresses: addresses,
          selectedAddress: selectedAddress,
          clearSelectedAddress: selectedAddress == null,
          pairedDevices: devices,
          extraEndpoints: settings.extraEndpoints,
          relayUrl: settings.relayUrl,
          loading: true,
          hasError: false,
          clearOffer: true,
        ),
      );

      if (!state.canPair || selectedAddress == null) {
        await _agent.stopQrSession();
        if (_isCurrent(operationId)) {
          emit(state.copyWith(loading: false, clearOffer: true));
        }
        return;
      }

      await _startFor(selectedAddress);
      if (!_isCurrent(operationId)) return;
      final offer = _agent.currentOffer;
      emit(
        state.copyWith(offer: offer, clearOffer: offer == null, loading: false),
      );
    } on Object {
      await _stopQuietly();
      if (_isCurrent(operationId)) {
        emit(state.copyWith(loading: false, hasError: true, clearOffer: true));
      }
    }
  }

  /// The retry affordance for a failed embedded-server start: restart the
  /// server, then re-mirror its state (and mint a new offer when it listens).
  Future<void> retryEmbeddedServer() async {
    if (!_qrSessionVisible) return;
    emit(state.copyWith(loading: true, hasError: false, clearOffer: true));
    try {
      await _backends.current.restart();
    } on Object {
      // Keep going: refresh() below re-mirrors the handle, so a still-down
      // server lands the UI back on the retry affordance.
    }
    await refresh();
  }

  Future<void> selectSshBackend(ConnectSshBackendKind kind) async {
    try {
      await _backends.select(kind);
      await _agent.replaceSshBackend(_backends.current);
      await refresh();
      if (!isClosed) {
        emit(state.copyWith(sshBackend: _backends.kind, rePairNotice: true));
      }
    } on Object {
      try {
        await _agent.replaceSshBackend(_backends.current);
      } on Object {
        // Keep the originating switch failure as the UI error.
      }
      if (!isClosed) {
        emit(state.copyWith(sshBackend: _backends.kind, hasError: true));
      }
    }
  }

  void ackRePairNotice() {
    if (isClosed) return;
    emit(state.copyWith(rePairNotice: false));
  }

  Future<void> selectAddress(String address) async {
    if (!_qrSessionVisible) return;
    if (!state.networkAddresses.any((item) => item.address == address)) return;
    emit(
      state.copyWith(
        selectedAddress: address,
        loading: true,
        hasError: false,
        clearOffer: true,
      ),
    );
    final operationId = ++_operationId;
    try {
      await _startFor(address);
      if (!_isCurrent(operationId)) return;
      final offer = _agent.currentOffer;
      emit(
        state.copyWith(offer: offer, clearOffer: offer == null, loading: false),
      );
    } on Object {
      await _stopQuietly();
      if (_isCurrent(operationId)) {
        emit(state.copyWith(loading: false, hasError: true, clearOffer: true));
      }
    }
  }

  Future<void> regenerateQr() async {
    if (!_qrSessionVisible || state.offer == null) return;
    emit(state.copyWith(loading: true, hasError: false));
    try {
      await _agent.regenerateQr();
      if (!_qrSessionVisible || isClosed) return;
      final offer = _agent.currentOffer;
      emit(
        state.copyWith(offer: offer, clearOffer: offer == null, loading: false),
      );
    } on Object {
      await _stopQuietly();
      if (!isClosed) {
        emit(state.copyWith(loading: false, hasError: true, clearOffer: true));
      }
    }
  }

  Future<void> saveSettings({
    required List<SshReachabilityEndpoint> extraEndpoints,
    required String relayUrl,
  }) async {
    emit(state.copyWith(saving: true, hasError: false));
    final trimmedRelayUrl = relayUrl.trim();
    try {
      await _settingsStore.save(
        extraEndpoints: extraEndpoints,
        relayUrl: relayUrl,
      );
      await _applyRelaySettings(trimmedRelayUrl);
      await _agent.updateExtraEndpoints(extraEndpoints);
      if (!isClosed) {
        final offer = _agent.currentOffer;
        emit(
          state.copyWith(
            offer: offer,
            clearOffer: offer == null,
            extraEndpoints: List.unmodifiable(extraEndpoints),
            relayUrl: trimmedRelayUrl,
            saving: false,
          ),
        );
      }
    } on Object {
      if (!isClosed) {
        emit(state.copyWith(saving: false, hasError: true));
      }
    }
  }

  /// The outbound register socket follows the saved URL for the whole app
  /// lifetime; QR visibility never affects it.
  Future<void> _applyRelaySettings(String relayUrl) async {
    if (relayUrl.isEmpty) {
      await _agent.disableRelay();
      return;
    }
    final uri = Uri.tryParse(relayUrl);
    if (uri == null || (uri.scheme != 'ws' && uri.scheme != 'wss')) {
      throw const FormatException('relay URL must be ws:// or wss://');
    }
    await _agent.enableRelay(
      appDataRoot: _appDataRoot,
      registration: ConnectRelayRegistration(
        url: uri.toString(),
        endpointHost: uri.host,
        endpointPort: uri.port == 0
            ? (uri.scheme == 'wss' ? 443 : 80)
            : uri.port,
      ),
    );
  }

  /// Revoking removes the device's registered key and relay grant hash
  /// together, so the next SSH auth and any relay dial both fail.
  Future<void> revokeDevice(String deviceId) async {
    try {
      final key = await _deviceStore.publicKeyForDevice(deviceId);
      if (key != null) {
        final system = _backends.system;
        if (system != null) {
          await system.revokePublicKey(key);
        }
        if (!identical(_backends.current, system)) {
          await _backends.current.revokePublicKey(key);
        }
      }
      await _deviceStore.revokeDevice(deviceId);
      if (!isClosed) {
        emit(state.copyWith(pairedDevices: await _loadPairedDevices()));
      }
    } on Object {
      if (!isClosed) emit(state.copyWith(hasError: true));
    }
  }

  Future<void> closeQrSession() async {
    if (!_qrSessionVisible) return;
    _qrSessionVisible = false;
    _operationId += 1;
    await _agent.stopQrSession();
    if (!isClosed) {
      emit(state.copyWith(loading: false, clearOffer: true));
    }
  }

  Future<void> _startFor(String address) => _agent.startQrSession(
    advertiseAddress: address,
    username: _username,
    displayName: _displayName,
    appDataRoot: _appDataRoot,
  );

  /// The presence state mirrored from the embedded server handle.
  SshdPresenceSnapshot _presenceSnapshot() {
    final backend = _backends.current;
    final listening = backend.isListening;
    return SshdPresenceSnapshot(
      listening: listening,
      port: listening ? backend.port : 0,
      fingerprints: listening
          ? backend.hostKeyFingerprints
                .where((value) => value.startsWith('SHA256:'))
                .toList(growable: false)
          : const <String>[],
    );
  }

  Future<List<ConnectPairedDevice>> _loadPairedDevices() async {
    final devices = await _deviceStore.listDevices();
    return devices
        .map(
          (device) => ConnectPairedDevice(
            deviceId: device.deviceId,
            name: device.deviceName ?? device.deviceId,
          ),
        )
        .toList(growable: false);
  }

  Future<void> _stopQuietly() async {
    try {
      await _agent.stopQrSession();
    } on Object {
      // Preserve the originating operation failure for the UI state.
    }
  }

  bool _isCurrent(int operationId) =>
      !isClosed && _qrSessionVisible && operationId == _operationId;

  @override
  Future<void> close() async {
    await closeQrSession();
    return super.close();
  }
}
