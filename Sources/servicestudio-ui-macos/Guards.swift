import Foundation

/// Safety rules enforced in code, so they hold even if an agent ignores the skill.
enum Guards {
    /// SS_ALLOWED_ENVS: comma-separated host names (or parts of them) the server may act on,
    /// e.g. "mycompany-dev.outsystemscloud.com". Unset means read-only: actions are refused.
    static let allowedEnvironments: [String] = (ProcessInfo.processInfo.environment["SS_ALLOWED_ENVS"] ?? "")
        .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }

    /// SS_TRUSTED_ENVS: hosts (or parts of them) where the once-per-session Allow dialog is skipped.
    /// Meant for a personal environment while testing. A trusted host must also be in SS_ALLOWED_ENVS,
    /// and Create, Publish, Merge, Don't Save and Delete still ask every time.
    static let trustedEnvironments: [String] = (ProcessInfo.processInfo.environment["SS_TRUSTED_ENVS"] ?? "")
        .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }

    /// A host matches a configured name exactly, or as a subdomain of it ("acme-dev.outsystemscloud.com"
    /// matches only that host). Until 0.2.1 this was a substring match, which let a look-alike host
    /// such as "xacme-dev.outsystemscloud.com" through.
    static func hostMatches(_ host: String, _ pattern: String) -> Bool {
        let h = host.trimmingCharacters(in: .whitespaces).lowercased()
        guard !h.isEmpty, !pattern.isEmpty else { return false }
        return h == pattern || h.hasSuffix("." + pattern)
    }

    static func environmentTrusted(_ host: String?) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty, environmentAllowed(host) else { return false }
        return trustedEnvironments.contains { hostMatches(host, $0) }
    }

    static func environmentAllowed(_ host: String?) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return false }
        return allowedEnvironments.contains { hostMatches(host, $0) }
    }

    /// Refuse actions unless Service Studio is connected to an allowed environment.
    /// While the environment tab says "not connected", actions are allowed so the agent can reach the
    /// Connect screen; credentials are always typed by the user. When no environment tab can be read at
    /// all (accessibility can time out while Service Studio is busy), refuse: until 0.2.1 that case
    /// skipped both the allowlist and the session approval. `allowNoEnvironment` lets one click on
    /// "Connect to environment" through, for a Service Studio that has not connected yet.
    static func checkEnvironment(_ tabs: [Tab], allowNoEnvironment: Bool = false) -> String? {
        if allowedEnvironments.isEmpty {
            return "Actions are disabled: SS_ALLOWED_ENVS is not set. Add the allowed environment host to the server's configuration."
        }
        guard let env = tabs.first(where: { $0.kind == .environment }) else {
            if allowNoEnvironment { return nil }
            return "Refused: could not read Service Studio's environment tab, so the allowlist cannot be checked. Call ss_state and try again. If Service Studio is not connected yet, use ss_click_text \"Connect to environment\" and let the user sign in."
        }
        if env.label.localizedCaseInsensitiveContains("not connected") { return nil }
        let host = SS.parseEnvironment(env.label)?.host ?? env.label
        if environmentAllowed(host) { return nil }
        return "Refused: Service Studio is connected to '\(host)', which is not in SS_ALLOWED_ENVS."
    }

    /// Hosts the person at the Mac has approved for this server session.
    /// The allowlist alone is not enough: an agent with shell access could edit its own configuration,
    /// so the first action on each environment also needs an explicit Allow in a system dialog.
    private(set) static var approvedHosts: Set<String> = []

    static func currentHost(_ tabs: [Tab]) -> String? {
        guard let env = tabs.first(where: { $0.kind == .environment }),
              !env.label.localizedCaseInsensitiveContains("not connected") else { return nil }
        return (SS.parseEnvironment(env.label)?.host ?? env.label).lowercased()
    }

    static func isApproved(_ tabs: [Tab]) -> Bool {
        guard let host = currentHost(tabs) else { return true }
        return approvedHosts.contains(host)
    }

    /// Use before every action: allowlist check, then a one-time Allow per environment per session.
    static func authorise(_ tabs: [Tab], allowNoEnvironment: Bool = false) -> String? {
        if let reason = checkEnvironment(tabs, allowNoEnvironment: allowNoEnvironment) { return reason }
        guard let host = currentHost(tabs), !approvedHosts.contains(host) else { return nil }
        if environmentTrusted(host) {
            approvedHosts.insert(host)
            Log.info("session approval skipped for trusted environment \(host) (SS_TRUSTED_ENVS)")
            return nil
        }
        let ok = confirm("An agent wants to control Service Studio on \(host) for this session. It can open modules, change dependencies and create modules there. Allow?")
        if ok {
            approvedHosts.insert(host)
            Log.info("session approved for \(host)")
            return nil
        }
        return "Refused: the person at the Mac did not allow agent actions on '\(host)' for this session."
    }

    /// Clicks on these labels change the shared environment or throw work away.
    /// They need a yes from the person at the Mac, through a system dialog the agent cannot click.
    static let confirmLabels = ["create app", "create module", "1-click publish", "publish", "don't save",
                                "dont save", "merge", "overwrite", "delete", "discard", "remove",
                                // "Refresh all" in Manage Dependencies changes the module (seen as a
                                // contains match for "All", 11 Dec 2026). "Replace" on macOS's
                                // "already exists" sheet overwrites a local file.
                                "refresh all", "replace"]

    /// SS_TRUSTED_ACTIONS: hosts where Create App, Create Module and Don't Save are clicked without the
    /// per-click dialog. Publish, Merge, Delete, Remove and the rest still ask. The host must also be allowed.
    static let trustedActionHosts: [String] = (ProcessInfo.processInfo.environment["SS_TRUSTED_ACTIONS"] ?? "")
        .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
    static let trustableLabels = ["create app", "create module", "don't save", "dont save"]

    /// True when this click may skip the per-click dialog: trusted host, and every risky label in the
    /// text is one of the trustable ones.
    static func actionTrusted(_ text: String, host: String?) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty, environmentAllowed(host),
              trustedActionHosts.contains(where: { hostMatches(host, $0) }) else { return false }
        let t = Match.norm(text).replacingOccurrences(of: "\u{2019}", with: "'")
        let hits = confirmLabels.filter { t.contains(Match.norm($0)) }
        return !hits.isEmpty && hits.allSatisfy { trustableLabels.contains($0) }
    }

    static func needsConfirmation(_ text: String) -> Bool {
        let t = Match.norm(text).replacingOccurrences(of: "’", with: "'")
        return confirmLabels.contains { t.contains(Match.norm($0)) }
    }

    /// Menu items the agent may never use. "MCP Server" is the agent's own permission setting.
    static let blockedMenu = ["mcp server", "quit", "hide", "settings", "autofill", "dictation", "emoji",
                              "full screen", "services", "about service studio", "start 30-day trial",
                              "open a support case", "book a meeting"]

    /// Menu items that change the shared environment, overwrite work or leave Service Studio.
    static let confirmMenu = ["publish", "upload", "clone", "convert", "merge", "switch environment",
                              "delete", "service center", "configure tenant", "download", "debug",
                              "abort", "import", "remove all", "replace all", "open consumers"]

    static func menuPolicy(_ path: String) -> (blocked: Bool, confirm: Bool) {
        let p = SS.normMenu(path)
        if blockedMenu.contains(where: { p.contains($0) }) { return (true, false) }
        return (false, confirmMenu.contains(where: { p.contains($0) }))
    }

    /// Screen text, menu paths and file names quoted in an Allow dialog: one line, at most 60 characters,
    /// so text shown inside Service Studio cannot add its own wording to the question.
    static func quoted(_ s: String, max: Int = 60) -> String {
        let oneLine = String(s.unicodeScalars.map { (u: Unicode.Scalar) -> Character in
            CharacterSet.controlCharacters.contains(u) ? " " : Character(u)
        })
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        return oneLine.count > max ? String(oneLine.prefix(max)) + "..." : oneLine
    }

    /// Ask the person at the Mac. Returns true only on an explicit Allow within 60 seconds.
    static func confirm(_ question: String) -> Bool {
        let clean = quoted(question, max: 400)
        let escaped = clean.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        display dialog "\(escaped)" with title "servicestudio-ui-macos" buttons {"Deny", "Allow"} default button "Deny" cancel button "Deny" with icon caution giving up after 60
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        let s = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return p.terminationStatus == 0 && s.contains("button returned:Allow") && !s.contains("gave up:true")
    }

    /// Never act inside Service Studio's own MCP session approval prompt. A person approves agent sessions.
    /// Only applied to small dialogs, so a module list that contains "MCPServer" does not trip it.
    static func isMCPApproval(_ els: [Element]) -> Bool {
        guard els.count < 40 else { return false }
        let all = els.map { $0.text.lowercased() }.joined(separator: " ")
        return all.contains("mcp") && (all.contains("allow") || all.contains("session") || all.contains("agent"))
    }
}
