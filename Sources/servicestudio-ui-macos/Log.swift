import Foundation

enum Log {
    static func info(_ s: String) {
        FileHandle.standardError.write(("[servicestudio-ui-macos] " + s + "\n").data(using: .utf8)!)
    }
}

/// Append-only record of every tool call: what was asked, what the screen showed, what was done.
/// ~/Library/Logs/servicestudio-ui-macos/audit.jsonl
enum Audit {
    static let url: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/servicestudio-ui-macos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("audit.jsonl")
    }()
    static let formatter = ISO8601DateFormatter()

    static func record(_ entry: [String: Any]) {
        var e = entry
        e["ts"] = formatter.string(from: Date())
        guard JSONSerialization.isValidJSONObject(e),
              let d = try? JSONSerialization.data(withJSONObject: e, options: [.sortedKeys]) else { return }
        let line = d + "\n".data(using: .utf8)!
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(line)
            try? h.close()
        } else {
            try? line.write(to: url)
        }
    }
}
