import AppKit

enum Input {
    private static func post(_ type: CGEventType, _ p: CGPoint, clickState: Int64 = 1, flags: CGEventFlags = [],
                             button: CGMouseButton = .left) {
        let e = CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: type,
                        mouseCursorPosition: p, mouseButton: button)
        e?.setIntegerValueField(.mouseEventClickState, value: clickState)
        if !flags.isEmpty { e?.flags = flags }
        e?.post(tap: .cghidEventTap)
    }

    static func move(_ p: CGPoint) { post(.mouseMoved, p) }

    /// `flags` adds a modifier to the click, e.g. .maskCommand to add a row to a multi-selection.
    /// Some UI frameworks (Avalonia included) read the live keyboard state rather than the flags on the
    /// mouse event, so the modifier key is also physically held down around the click.
    static func click(_ p: CGPoint, double: Bool = false, flags: CGEventFlags = []) {
        let modifierKey: CGKeyCode? = flags.contains(.maskCommand) ? 55 : (flags.contains(.maskShift) ? 56 : nil)
        let src = CGEventSource(stateID: .hidSystemState)
        if let k = modifierKey {
            let down = CGEvent(keyboardEventSource: src, virtualKey: k, keyDown: true)
            down?.flags = flags
            down?.post(tap: .cghidEventTap)
            usleep(60_000)
        }
        defer {
            if let k = modifierKey {
                usleep(40_000)
                CGEvent(keyboardEventSource: src, virtualKey: k, keyDown: false)?.post(tap: .cghidEventTap)
            }
        }
        post(.mouseMoved, p)
        usleep(80_000)
        post(.leftMouseDown, p, clickState: 1, flags: flags)
        usleep(40_000)
        post(.leftMouseUp, p, clickState: 1, flags: flags)
        if double {
            usleep(60_000)
            post(.leftMouseDown, p, clickState: 2)
            usleep(40_000)
            post(.leftMouseUp, p, clickState: 2)
        }
    }

    /// Right-click: opens a context menu. Used for commands that exist only there, such as an entity's
    /// View or Edit Data.
    static func rightClick(_ p: CGPoint) {
        post(.mouseMoved, p)
        usleep(80_000)
        post(.rightMouseDown, p, button: .right)
        usleep(40_000)
        post(.rightMouseUp, p, button: .right)
    }

    static func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
        let src = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false)
        down?.flags = flags
        up?.flags = flags
        down?.post(tap: .cghidEventTap)
        usleep(30_000)
        up?.post(tap: .cghidEventTap)
    }

    /// Type by pasting, then put the user's clipboard back. Typing key by key could fire IDE shortcuts.
    static func paste(_ text: String) {
        let pb = NSPasteboard.general
        let saved: [[NSPasteboard.PasteboardType: Data]] = (pb.pasteboardItems ?? []).map { item in
            var d: [NSPasteboard.PasteboardType: Data] = [:]
            for t in item.types { if let v = item.data(forType: t) { d[t] = v } }
            return d
        }
        pb.clearContents()
        pb.setString(text, forType: .string)
        key(9, .maskCommand)  // kVK_ANSI_V
        usleep(300_000)       // let Service Studio read the pasteboard before restoring it
        pb.clearContents()
        let items = saved.map { d -> NSPasteboardItem in
            let it = NSPasteboardItem()
            for (t, v) in d { it.setData(v, forType: t) }
            return it
        }
        if !items.isEmpty { pb.writeObjects(items) }
    }

    /// The only key combinations the server will send. Everything else is refused,
    /// in particular Cmd+Q (quits Service Studio on macOS) and Cmd+W.
    static let allowedKeys: [String: (CGKeyCode, CGEventFlags)] = [
        "cmd+o": (31, .maskCommand),          // Open from Environment (not yet confirmed on macOS)
        "cmd+d": (2, .maskCommand),           // Manage Dependencies (confirmed on macOS)
        "shift+cmd+d": (2, [.maskCommand, .maskShift]),  // Remove Unused Dependencies (menu shortcut on macOS)
        "cmd+f": (3, .maskCommand),           // find in module
        "cmd+1": (18, .maskCommand), "cmd+2": (19, .maskCommand),  // View > Show Processes / Interface
        "cmd+3": (20, .maskCommand), "cmd+4": (21, .maskCommand),  // View > Show Logic / Data
        "cmd+a": (0, .maskCommand),           // select all in the focused field
        "return": (36, []), "enter": (36, []),
        "tab": (48, []), "shift+tab": (48, .maskShift),
        "escape": (53, []),
        "up": (126, []), "down": (125, []),
        "delete": (51, []),
    ]
}
