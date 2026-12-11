// servicestudio-ui-macos: drives the OutSystems Service Studio 11 UI on macOS for coding agents.
// Speaks MCP over stdio (newline-delimited JSON-RPC). stdout is the protocol; logs go to stderr.

import AppKit
import ApplicationServices

_ = NSApplication.shared  // window server connection for a CLI process
// Never let one slow accessibility call block a tool for long (default is about 6 s per call).
AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)

Log.info("servicestudio-ui-macos \(Server.version) starting (allowed environments: \(Guards.allowedEnvironments.isEmpty ? "none set, actions disabled" : Guards.allowedEnvironments.joined(separator: ", ")))")
if !Guards.trustedEnvironments.isEmpty {
    Log.info("session approval skipped for: \(Guards.trustedEnvironments.joined(separator: ", ")) (SS_TRUSTED_ENVS)")
}
if !Guards.trustedActionHosts.isEmpty {
    Log.info("Create App, Create Module and Don't Save clicked without asking on: \(Guards.trustedActionHosts.joined(separator: ", ")) (SS_TRUSTED_ACTIONS)")
}
OCR.warmUp()

let server = Server()
while let line = readLine(strippingNewline: true) {
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { continue }
    await server.handle(trimmed)
}
Log.info("stdin closed, exiting")
