import AppKit
import ApplicationServices

struct WinInfo {
    let id: CGWindowID
    let title: String
    let frame: CGRect  // global top-left points
}

struct Tab {
    enum Kind: String { case environment, module, browser, other }
    let kind: Kind
    let label: String
    let active: Bool
    var frame: CGRect = .zero  // global top-left points, from accessibility
    var closeButton: CGRect? = nil  // the tab's close (×) button, an AXButton inside the tab's right edge
}

/// Everything that is specific to the Service Studio process and its windows.
enum SS {
    /// Service Studio on macOS is a launcher bundle wrapping the real app at
    /// ServiceStudio.app/Contents/Resources/app/ServiceStudio.app. Always target the inner one.
    /// Never activate the outer bundle by path: that starts a second instance.
    static func app() -> NSRunningApplication? {
        let apps = NSWorkspace.shared.runningApplications.filter {
            ($0.localizedName ?? "").localizedCaseInsensitiveContains("Service Studio")
                || ($0.bundleURL?.lastPathComponent ?? "") == "ServiceStudio.app"
        }
        return apps.first { ($0.bundleURL?.path ?? "").contains("/Contents/Resources/app/") } ?? apps.first
    }

    /// Bring Service Studio forward. Dialogs capture blank while the app is in the background.
    static func activate(_ app: NSRunningApplication, force: Bool = false) {
        if !force && NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { return }
        app.activate(options: [])
        usleep(700_000)
    }

    /// On-screen Service Studio windows, front to back.
    static func windows(_ app: NSRunningApplication) -> [WinInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        var out: [WinInfo] = []
        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == app.processIdentifier,
                  (w[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: b as CFDictionary),
                  frame.width > 40, frame.height > 40,
                  let num = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { continue }
            out.append(WinInfo(id: CGWindowID(num), title: w[kCGWindowName as String] as? String ?? "", frame: frame))
        }
        return out
    }

    static func mainWindow(_ wins: [WinInfo]) -> WinInfo? {
        wins.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    /// The frontmost window when it is not the main window: a modal dialog such as
    /// Open from Environment or Manage Dependencies.
    static func dialog(_ wins: [WinInfo]) -> WinInfo? {
        guard let front = wins.first, let main = mainWindow(wins), front.id != main.id else { return nil }
        return front
    }

    static func contains(_ p: CGPoint, in wins: [WinInfo]) -> Bool {
        wins.contains { $0.frame.contains(p) }
    }

    /// Clicks and keys are posted system-wide, so they reach whatever app is in front. Bring Service Studio
    /// forward and wait until macOS reports it frontmost; false if it never gets there (macOS can refuse
    /// an activation request). Added in 0.2.1: before that, input was sent without this check.
    static func ensureFront(_ app: NSRunningApplication, timeout: TimeInterval = 1.5) -> Bool {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { return true }
        app.activate(options: [])
        let t0 = Date()
        while Date().timeIntervalSince(t0) < timeout {
            usleep(100_000)
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { return true }
        }
        return false
    }

    /// The app whose window is topmost at `p`, if it is not Service Studio; nil when a click there reaches
    /// Service Studio. `contains` only checks geometry, so a window of another app (or an Allow dialog)
    /// lying over Service Studio would otherwise take the click.
    static func coveringApp(_ p: CGPoint, _ app: NSRunningApplication) -> String? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return "an unknown window" }
        for w in list {  // front to back
            guard let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: b as CFDictionary), frame.contains(p) else { continue }
            if let alpha = (w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue, alpha < 0.05 { continue }
            // Only ordinary and floating windows (below the Dock's level, 20) can cover Service Studio. The
            // Dock keeps a full-screen window at layer 20 that clicks pass through, and the menu bar and
            // Service Studio's own context menus sit higher; counting them refused every click (12 Dec 2026).
            // A floating window such as a Stickies note set to Float on Top is layer 3 and still counts.
            let layer = (w[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            if layer >= 20 { continue }
            let owner = w[kCGWindowOwnerName as String] as? String ?? "an unknown app"
            if owner == "Window Server" { continue }
            if (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == app.processIdentifier { return nil }
            return owner
        }
        return "no window"
    }

    // MARK: Accessibility: tab names are the one part of the UI that AX exposes reliably.

    /// Tabs only live in the strip at the top of the main window, so the walk skips the large
    /// content panes (the module editor can have thousands of nodes) and stops after a short deadline.
    /// Accessibility calls also get a short messaging timeout: by default each call can block for
    /// about 6 seconds when Service Studio is busy, which once stalled ss_state for minutes.
    static func tabs(_ app: NSRunningApplication, deadline: TimeInterval = 1.5) -> [Tab] {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.3)
        var radios: [(title: String, frame: CGRect, selected: Bool)] = []
        var texts: [(text: String, frame: CGRect)] = []
        var buttons: [CGRect] = []
        var visited = 0
        let t0 = Date()
        var windowTop: CGFloat = .greatestFiniteMagnitude

        func walk(_ el: AXUIElement, depth: Int) {
            guard depth < 18, visited < 1500, Date().timeIntervalSince(t0) < deadline else { return }
            visited += 1
            AXUIElementSetMessagingTimeout(el, 0.3)
            let role = axString(el, kAXRoleAttribute) ?? ""
            if role == "AXWindow", let f = axFrame(el) { windowTop = min(windowTop, f.minY) }
            // Skip content panes below the tab strip: tall areas that start lower than the strip.
            if role != "AXWindow", role != "AXTabGroup", let f = axFrame(el),
               f.minY > windowTop + 25, f.height > 200 { return }
            if role == "AXRadioButton", let f = axFrame(el) {
                let title = axString(el, kAXTitleAttribute) ?? axString(el, kAXDescriptionAttribute) ?? ""
                // Avalonia reports the active tab through AXSelected; AXValue is a fallback.
                let selected = (axAttr(el, kAXSelectedAttribute) as? NSNumber)?.boolValue == true
                    || (axAttr(el, kAXValueAttribute) as? NSNumber)?.intValue == 1
                radios.append((title, f, selected))
            } else if role == "AXButton", let f = axFrame(el), f.width <= 24, f.height <= 24 {
                buttons.append(f)
            } else if role == "AXStaticText", let f = axFrame(el) {
                let t = axString(el, kAXValueAttribute) ?? axString(el, kAXTitleAttribute) ?? ""
                if !t.isEmpty { texts.append((t, f)) }
            }
            for child in axChildren(el) { walk(child, depth: depth + 1) }
        }
        for w in (axAttr(root, kAXWindowsAttribute) as? [AXUIElement]) ?? [] { walk(w, depth: 0) }

        return radios.map { r in
            let label = texts.first { r.frame.insetBy(dx: -2, dy: -2).contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }?.text ?? ""
            let kind: Tab.Kind
            if r.title.contains("ServerPageTopLevelView") { kind = .environment }
            else if r.title.contains("AggregatorView") { kind = .module }
            else if r.title.contains("BrowserView") { kind = .browser }
            else { kind = .other }
            // Close button: small button inside the tab, in its right-most 32 points (measured: 16x16, 8 pt from the edge).
            let close = buttons.first { b in
                r.frame.contains(CGPoint(x: b.midX, y: b.midY)) && b.midX > r.frame.maxX - 32
            }
            return Tab(kind: kind, label: label, active: r.selected, frame: r.frame, closeButton: close)
        }
    }

    /// "Development - host.outsystemscloud.com" -> ("Development", "host.outsystemscloud.com").
    static func parseEnvironment(_ label: String) -> (stage: String, host: String)? {
        guard let range = label.range(of: " - ") else { return nil }
        return (String(label[..<range.lowerBound]), String(label[range.upperBound...]))
    }

    /// "* Module (App)" -> ("Module", "App", unsaved: true).
    static func parseModule(_ label: String) -> (module: String, app: String, unsaved: Bool) {
        var s = label.trimmingCharacters(in: .whitespaces)
        let unsaved = s.hasPrefix("*")
        if unsaved { s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces) }
        if let open = s.lastIndex(of: "("), s.hasSuffix(")") {
            let module = s[..<open].trimmingCharacters(in: .whitespaces)
            let app = s[s.index(after: open)..<s.index(before: s.endIndex)]
            return (module, String(app), unsaved)
        }
        return (s, "", unsaved)
    }
}

// MARK: - Menus (Service Studio's window menus exist only while its window is key)

struct MenuItem {
    let path: [String]
    let enabled: Bool
    let shortcut: String?
    let element: AXUIElement
    var pathString: String { path.joined(separator: " > ") }
}

extension SS {
    static func menuItems(_ app: NSRunningApplication) -> [MenuItem] {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 1.0)
        guard let bar = axAttr(root, kAXMenuBarAttribute) else { return [] }
        var out: [MenuItem] = []
        func walk(_ el: AXUIElement, _ prefix: [String], _ depth: Int) {
            guard depth < 5 else { return }
            for child in axChildren(el) {
                let role = axString(child, kAXRoleAttribute) ?? ""
                if role == "AXMenu" { walk(child, prefix, depth); continue }
                guard let title = axString(child, kAXTitleAttribute) else { continue }  // separators have no title
                let path = prefix + [title]
                if role == "AXMenuItem" {
                    var shortcut: String? = nil
                    // Printable key from AXMenuItemCmdChar; function keys (F5 for publish, for example) come
                    // through as a virtual key code instead.
                    let rawChar = axString(child, kAXMenuItemCmdCharAttribute)?.trimmingCharacters(in: .whitespaces) ?? ""
                    let printable = rawChar.unicodeScalars.count == 1 && rawChar.unicodeScalars.allSatisfy { $0.value >= 0x21 && $0.value < 0x7F }
                    let vk = (axAttr(child, kAXMenuItemCmdVirtualKeyAttribute) as? NSNumber)?.intValue
                    let fkeys: [Int: String] = [122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6", 98: "f7",
                                                100: "f8", 101: "f9", 109: "f10", 103: "f11", 111: "f12"]
                    let key: String? = printable ? rawChar.lowercased() : vk.flatMap { fkeys[$0] }
                    if let key {
                        let m = (axAttr(child, kAXMenuItemCmdModifiersAttribute) as? NSNumber)?.intValue ?? 0
                        var parts: [String] = []
                        if m & 4 != 0 { parts.append("ctrl") }
                        if m & 2 != 0 { parts.append("option") }
                        if m & 1 != 0 { parts.append("shift") }
                        if m & 8 == 0 { parts.append("cmd") }
                        parts.append(key)
                        shortcut = parts.joined(separator: "+")
                    }
                    let enabled = (axAttr(child, kAXEnabledAttribute) as? Bool) ?? false
                    out.append(MenuItem(path: path, enabled: enabled, shortcut: shortcut, element: child))
                }
                walk(child, path, depth + 1)
            }
        }
        walk(bar as! AXUIElement, [], 0)
        return out
    }

    /// Compare menu paths ignoring case, trailing "..." or "…", and spacing around ">".
    static func normMenu(_ s: String) -> String {
        s.components(separatedBy: ">").map {
            $0.trimmingCharacters(in: .whitespaces).lowercased()
                .replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "")
                .trimmingCharacters(in: .whitespaces)
        }.joined(separator: ">")
    }
}

// MARK: - AX helpers

func axAttr(_ el: AXUIElement, _ name: String) -> AnyObject? {
    var v: AnyObject?
    return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
}

func axString(_ el: AXUIElement, _ name: String) -> String? {
    guard let v = axAttr(el, name) else { return nil }
    if let s = v as? String { return s.isEmpty ? nil : s }
    return nil
}

func axFrame(_ el: AXUIElement) -> CGRect? {
    guard let p = axAttr(el, kAXPositionAttribute), let s = axAttr(el, kAXSizeAttribute) else { return nil }
    var pt = CGPoint.zero, sz = CGSize.zero
    AXValueGetValue(p as! AXValue, .cgPoint, &pt)
    AXValueGetValue(s as! AXValue, .cgSize, &sz)
    return CGRect(origin: pt, size: sz)
}

func axChildren(_ el: AXUIElement) -> [AXUIElement] {
    (axAttr(el, kAXChildrenAttribute) as? [AXUIElement]) ?? []
}
