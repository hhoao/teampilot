/// Result of linking a provider's credential path into a shared home.
///
/// Claude-only outcome vocabulary (global `~/.claude` link vs isolated copy).
enum CredentialLinkResult { alreadyPresent, linked, copied, missing }
