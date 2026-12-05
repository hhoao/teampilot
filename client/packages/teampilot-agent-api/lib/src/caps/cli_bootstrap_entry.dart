/// Marker interface for per-CLI bootstrap entries.
///
/// Each CLI package may define a concrete entry class holding runtime services
/// (credentials, model catalogs, …) injected after the home storage context is
/// ready.
abstract interface class CliBootstrapEntry {}
