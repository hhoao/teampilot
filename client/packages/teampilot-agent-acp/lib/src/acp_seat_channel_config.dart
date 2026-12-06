part of 'acp_seat_channel.dart';

/// Non-model config options: `session/set_config_option` for the selects and
/// booleans the agent advertises beside the model selector.
extension AcpSeatChannelConfig on AcpSeatChannel {
  /// Sets a select (`value_id`) config option other than the model selector.
  ///
  /// The model selector has its own [setModel]; this drives the remaining
  /// agent options (thought level, speed, …) through the same wire method.
  Future<void> setConfigOption(
    String configId,
    String value, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final option = _requireConfigOption(configId, 'select');
    if (!option.options.any((choice) => choice.value == value)) {
      throw ArgumentError.value(value, 'value', 'is not an advertised choice');
    }
    final response = await _connection.client.setSessionConfigOption(
      acpd.SetValueIdConfigOption(
        sessionId: _sessionId,
        configId: configId,
        value: value,
      ),
      timeout: timeout,
    );
    _applyConfigOptions(response.configOptions);
  }

  /// Sets a boolean config option the agent advertised.
  Future<void> setBooleanConfigOption(
    String configId,
    bool value, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    _requireConfigOption(configId, 'boolean');
    final response = await _connection.client.setSessionConfigOption(
      acpd.SetBooleanConfigOption(
        sessionId: _sessionId,
        configId: configId,
        value: value,
      ),
      timeout: timeout,
    );
    _applyConfigOptions(response.configOptions);
  }

  /// Finds an advertised option of [type], or throws.
  ConfigOptionSnapshot _requireConfigOption(String configId, String type) {
    if (_closed || _sessionId.isEmpty) {
      throw StateError(
        'Cannot set a config option without an open ACP session.',
      );
    }
    for (final option in _configOptions) {
      if (option.id != configId) continue;
      if (option.type != type) {
        throw ArgumentError.value(
          configId,
          'configId',
          'is not a $type option',
        );
      }
      return option;
    }
    throw StateError('The ACP agent does not advertise "$configId".');
  }
}
