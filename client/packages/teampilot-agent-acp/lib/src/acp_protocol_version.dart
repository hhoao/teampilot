/// The agent answered `initialize` with an ACP version this client cannot speak.
///
/// ACP requires the client to close the connection when the agent selects an
/// unsupported version. Carrying the raw value keeps the failure diagnosable
/// instead of surfacing a schema `FormatException`.
final class AcpUnsupportedProtocolVersion implements Exception {
  const AcpUnsupportedProtocolVersion(this.version);

  final Object? version;

  @override
  String toString() =>
      'ACP protocol version $version is not supported (client speaks 1)';
}
