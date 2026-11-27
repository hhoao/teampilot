enum OptionalPortStatus { available, unsupported, missingConfiguration }

/// An explicitly unavailable optional host capability, never a no-op service.
final class OptionalPort<T> {
  const OptionalPort.available(this.value)
    : status = OptionalPortStatus.available;

  const OptionalPort.unsupported()
    : status = OptionalPortStatus.unsupported,
      value = null;

  const OptionalPort.missingConfiguration()
    : status = OptionalPortStatus.missingConfiguration,
      value = null;

  final OptionalPortStatus status;
  final T? value;

  bool get isAvailable => status == OptionalPortStatus.available;

  T require() {
    if (!isAvailable || value == null) {
      throw StateError('Optional port is $status');
    }
    return value as T;
  }
}
