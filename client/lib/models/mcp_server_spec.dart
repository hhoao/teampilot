// Contract lives in package:teampilot_common (Spec 1/1B-4, §17.6⑤).
// Re-export keeps all 22 existing relative imports resolving without changes.
export 'package:teampilot_common/teampilot_common.dart'
    show McpServerSpec, StdioMcpServer, RemoteMcpServer;
