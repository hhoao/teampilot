/// A resolved PowerShell launcher. [isPwsh] distinguishes PowerShell 7 from
/// Windows PowerShell 5.1 so callers can report a fallback.
typedef PowerShellExecutable = ({String path, bool isPwsh});
