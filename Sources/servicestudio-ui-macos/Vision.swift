import AppKit
import CoreML
import ScreenCaptureKit
import Vision

struct Capture {
    let image: CGImage
    let region: CGRect  // global top-left points
    let scale: CGFloat
    let ms: Int
}

struct Element {
    let id: String
    let text: String
    let conf: Float
    let frame: CGRect  // global top-left points
    let norm: CGRect   // Vision normalised box, bottom-left origin

    var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }

    var json: [String: Any] {
        var j: [String: Any] = ["id": id, "text": text, "x": round1(frame.midX), "y": round1(frame.midY),
                                "w": round1(frame.width), "h": round1(frame.height)]
        if conf < 0.8 { j["low_confidence"] = true }
        return j
    }
}

func round1(_ v: CGFloat) -> Double { (Double(v) * 10).rounded() / 10 }

enum ScreenError: Error, CustomStringConvertible {
    case notRunning, noWindow, noDisplay, timeout(String)
    var description: String {
        switch self {
        case .notRunning: return "Service Studio is not running."
        case .noWindow: return "No on-screen Service Studio window (minimised, hidden, or on another Space?)."
        case .noDisplay: return "Could not find the display Service Studio is on."
        case .timeout(let what):
            let hint = CGPreflightScreenCaptureAccess() ? "" : " macOS reports no Screen Recording permission for the app that started this server."
            return "Screen capture did not finish (\(what)) within 10 seconds.\(hint) Grant Screen Recording (and Accessibility) to the app that runs the agent, such as Terminal, Kiro or VS Code, restart that app, and try again. Nothing was clicked."
        }
    }
}

/// Runs `op` but gives up after `seconds`. ScreenCaptureKit can wait forever when macOS refuses the capture
/// (seen 14 Dec 2026 when the server was started from VS Code: the tool call never returned). A task group would
/// still wait for the hung child, so this resumes a continuation from whichever finishes first.
final class OnceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
}

func withTimeout<T>(_ seconds: Double, _ what: String, _ op: @escaping () async throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<T, Error>) in
        let once = OnceBox()
        Task {
            do { let v = try await op(); if once.claim() { cont.resume(returning: v) } }
            catch { if once.claim() { cont.resume(throwing: error) } }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
            if once.claim() { cont.resume(throwing: ScreenError.timeout(what)) }
        }
    }
}

enum Screen {
    /// Capture the given global region (or all Service Studio windows on the main window's display).
    /// Native pixel scale for OCR quality; OCR boxes are normalised so there is no Retina drift.
    static func capture(_ app: NSRunningApplication, region: CGRect?) async throws -> Capture {
        let t0 = Date()
        let content = try await withTimeout(10, "listing windows") {
            try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        }
        let wins = content.windows.filter {
            $0.owningApplication?.processID == app.processIdentifier && $0.frame.width > 20 && $0.frame.height > 20
        }
        guard let main = wins.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else {
            throw ScreenError.noWindow
        }
        let mid = CGPoint(x: main.frame.midX, y: main.frame.midY)
        guard let display = content.displays.first(where: { $0.frame.contains(mid) })
                ?? content.displays.first(where: { $0.frame.intersects(main.frame) }) else { throw ScreenError.noDisplay }
        let onDisplay = wins.filter { $0.frame.intersects(display.frame) }
        let all = onDisplay.reduce(CGRect.null) { $0.union($1.frame) }
        let target = (region ?? all).intersection(display.frame)

        let filter = SCContentFilter(display: display, including: onDisplay)
        let scale = CGFloat(filter.pointPixelScale)
        let cfg = SCStreamConfiguration()
        cfg.sourceRect = target.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        cfg.width = max(1, Int((target.width * scale).rounded()))
        cfg.height = max(1, Int((target.height * scale).rounded()))
        cfg.showsCursor = false
        let img = try await withTimeout(10, "capturing the screen") {
            try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        }
        return Capture(image: img, region: target, scale: scale, ms: Int(Date().timeIntervalSince(t0) * 1000))
    }

    /// PNG with OCR boxes and ids drawn on it, base64 encoded, for include_image.
    static func annotatedPNG(_ cap: Capture, _ els: [Element]) -> String? {
        let W = cap.image.width, H = cap.image.height
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cap.image, in: CGRect(x: 0, y: 0, width: W, height: H))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        ctx.setStrokeColor(NSColor.systemRed.cgColor)
        ctx.setLineWidth(max(1, cap.scale))
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 9 * cap.scale), .foregroundColor: NSColor.systemRed,
            .backgroundColor: NSColor.white.withAlphaComponent(0.8),
        ]
        for e in els {
            let px = VNImageRectForNormalizedRect(e.norm, W, H)
            ctx.stroke(px)
            (e.id as NSString).draw(at: CGPoint(x: px.minX, y: px.maxY + 1), withAttributes: attrs)
        }
        NSGraphicsContext.current = nil
        guard let out = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, out, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return (data as Data).base64EncodedString()
    }
}

enum OCR {
    /// Vision loads its text model on first use (about 20 s cold). Do that at startup.
    static func warmUp() {
        Task.detached(priority: .utility) {
            let t0 = Date()
            let size = 64
            guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let img = ctx.makeImage() else { return }
            _ = try? OCR.run(img, region: CGRect(x: 0, y: 0, width: size, height: size))
            Log.info("OCR warm-up done in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
        }
    }

    enum Mode: String { case accurate, accurateCPU = "accurate-cpu", fast }

    /// Which mode produced the last result (reported by tools so a degraded read is visible).
    private(set) static var lastMode: Mode = .accurate

    /// Accurate mode first: fast mode misreads Service Studio's UI text badly.
    /// Seen on 10 Dec 2026: accurate mode suddenly returned nothing for a normal screen (system-wide, until
    /// a restart), while fast mode still worked. Accurate mode normally runs on the Neural Engine or GPU, so
    /// on an empty result for an image with real content, retry accurate on the CPU, then fall back to fast.
    static func run(_ image: CGImage, region: CGRect, minConf: Float = 0.3) throws -> [Element] {
        var els = try recognise(image, region: region, mode: .accurate, minConf: minConf)
        lastMode = .accurate
        if els.isEmpty && hasContent(image) {
            els = try recognise(image, region: region, mode: .accurateCPU, minConf: minConf)
            lastMode = .accurateCPU
            if els.isEmpty {
                els = try recognise(image, region: region, mode: .fast, minConf: minConf)
                lastMode = .fast
            }
            Log.info("OCR accurate mode returned nothing for a non-blank image; used \(lastMode.rawValue) (\(els.count) results)")
        }
        return els
    }

    /// True when the image is not a flat colour (a blank or black capture).
    static func hasContent(_ image: CGImage) -> Bool {
        guard let data = image.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else { return false }
        let bpr = image.bytesPerRow, bpp = image.bitsPerPixel / 8
        var seen = Set<Int>()
        let stepX = max(1, image.width / 60), stepY = max(1, image.height / 60)
        for y in stride(from: 0, to: image.height, by: stepY) {
            for x in stride(from: 0, to: image.width, by: stepX) {
                let o = y * bpr + x * bpp
                seen.insert((Int(ptr[o]) >> 4) << 8 | (Int(ptr[o + 1]) >> 4) << 4 | (Int(ptr[o + 2]) >> 4))
                if seen.count > 12 { return true }
            }
        }
        return false
    }

    private static func recognise(_ image: CGImage, region: CGRect, mode: Mode, minConf: Float) throws -> [Element] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = mode == .fast ? .fast : .accurate
        req.usesLanguageCorrection = false  // keep identifiers like GetCustomerById intact
        if mode == .accurateCPU {
            let cpu = MLComputeDevice.allComputeDevices.first { device in
                if case .cpu = device { return true }
                return false
            }
            if let cpu { req.setComputeDevice(cpu, for: .main) }
        }
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([req])
        var raw: [(String, Float, CGRect, CGRect)] = []
        for obs in req.results ?? [] {
            guard let cand = obs.topCandidates(1).first, cand.confidence >= minConf else { continue }
            let b = obs.boundingBox
            let f = CGRect(x: region.minX + b.minX * region.width,
                           y: region.minY + (1 - b.maxY) * region.height,
                           width: b.width * region.width, height: b.height * region.height)
            raw.append((cand.string, cand.confidence, f, b))
        }
        raw.sort { abs($0.2.minY - $1.2.minY) > 4 ? $0.2.minY < $1.2.minY : $0.2.minX < $1.2.minX }
        return raw.enumerated().map { Element(id: "e\($0.offset + 1)", text: $0.element.0, conf: $0.element.1,
                                              frame: $0.element.2, norm: $0.element.3) }
    }
}

// MARK: - Matching

enum Match {
    /// Lowercase, treat I/l/1/| as the same letter, drop leading bullets and symbols OCR adds from icons.
    static func norm(_ t: String) -> String {
        var s = t.lowercased()
        for (a, b) in [("l", "i"), ("1", "i"), ("|", "i")] { s = s.replacingOccurrences(of: a, with: b) }
        let lead = CharacterSet(charactersIn: "•*=-→›>/·© ")
        while let f = s.unicodeScalars.first, lead.contains(f) { s.removeFirst() }
        return s.trimmingCharacters(in: .whitespaces)
    }

    static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count), cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }

    static func similarity(_ a: String, _ b: String) -> Double {
        let d = levenshtein(Array(a), Array(b))
        return 1 - Double(d) / Double(max(a.count, b.count, 1))
    }

    enum Quality: String { case exact, contains, close }

    /// Ranked: exact (normalised), then contains, then close spelling (>= 0.8 similar).
    /// Close spelling catches OCR losing a letter that touches an icon ("IconBadge" read as "conBadge").
    /// Labels that wrap onto two lines (e.g. the "New / Application" tile) come back from OCR as two
    /// elements. Offer each pair of short texts stacked directly on top of each other as one more candidate.
    static func stackedPairs(_ els: [Element]) -> [Element] {
        var out: [Element] = []
        let short = els.filter { $0.text.count <= 30 }
        for a in short {
            for b in short where b.frame.minY > a.frame.midY {
                let gap = b.frame.minY - a.frame.maxY
                let lineH = max(a.frame.height, b.frame.height)
                guard gap > -2, gap < lineH * 1.2,
                      abs(a.frame.midX - b.frame.midX) < max(12, min(a.frame.width, b.frame.width) / 2) else { continue }
                out.append(Element(id: "\(a.id)+\(b.id)", text: a.text + " " + b.text, conf: min(a.conf, b.conf),
                                   frame: a.frame.union(b.frame), norm: a.norm.union(b.norm)))
            }
        }
        return out
    }

    static func find(_ els: [Element], _ query: String) -> [(Element, Quality)] {
        let q = norm(query)
        var scored: [(Element, Quality, Double)] = []
        // Only look at stacked pairs when the query has a space and no single element matches it.
        let singlesHit = els.contains { let t = norm($0.text); return t == q || t.contains(q) }
        let pool = (!singlesHit && q.contains(" ")) ? els + stackedPairs(els) : els
        for e in pool {
            let t = norm(e.text)
            if t.isEmpty { continue }
            let glyph = e.text.hasPrefix("Q ") || e.text.hasPrefix("q ") ? 0.5 : 0  // search-box magnifier
            if t == q || t == "q " + q { scored.append((e, .exact, 3 + Double(e.conf) - glyph)) }
            else if t.contains(q) { scored.append((e, .contains, 2 + Double(e.conf) - Double(t.count - q.count) / 100)) }
            else if q.count >= 5 {
                let sim = similarity(t, q)
                if sim >= 0.8 { scored.append((e, .close, sim)) }
            }
        }
        return scored.sorted { $0.2 > $1.2 }.map { ($0.0, $0.1) }
    }

    /// For "not found" errors: the closest texts on screen.
    static func nearest(_ els: [Element], _ query: String, _ n: Int = 5) -> [String] {
        let q = norm(query)
        return els.map { ($0.text, similarity(norm($0.text), q)) }
            .sorted { $0.1 > $1.1 }.prefix(n).map { $0.0 }
    }
}

// MARK: - Checkbox detection (pixel based, Service Studio dark theme)

enum BoxState: String { case ticked, unticked }
struct Checkbox { let state: BoxState; let center: CGPoint; let fill: Double }

enum Checkboxes {
    /// Scan left of an element's text along its row for a checkbox-sized square.
    /// Ticked = mostly accent purple (about RGB 72,65,209). Unticked = mostly pure black with a grey border.
    static func find(_ cap: Capture, _ e: Element, maxScan: CGFloat = 70) -> Checkbox? {
        guard let data = cap.image.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else { return nil }
        let bpr = cap.image.bytesPerRow, bpp = cap.image.bitsPerPixel / 8
        let alphaFirst = [.first, .premultipliedFirst, .noneSkipFirst].contains(cap.image.alphaInfo)
        let little = cap.image.bitmapInfo.contains(.byteOrder32Little)
        func px(_ x: Int, _ y: Int) -> (Int, Int, Int)? {
            guard x >= 0, y >= 0, x < cap.image.width, y < cap.image.height else { return nil }
            let o = y * bpr + x * bpp
            let c0 = Int(ptr[o]), c1 = Int(ptr[o + 1]), c2 = Int(ptr[o + 2]), c3 = Int(ptr[o + 3])
            if little { return (c2, c1, c0) }        // BGRA / BGRX in memory
            return alphaFirst ? (c1, c2, c3) : (c0, c1, c2)
        }
        let s = cap.scale
        let size = Int((12 * s).rounded())
        let rowY = Int(((e.frame.midY - cap.region.minY) * s).rounded())
        let startX = Int(((e.frame.minX - cap.region.minX) * s).rounded())
        var hit: (state: BoxState, first: Int, last: Int, fill: Double)? = nil

        func result(_ h: (state: BoxState, first: Int, last: Int, fill: Double)) -> Checkbox? {
            // A checkbox is about 16 points wide, so the run of qualifying windows is short (10-11 measured).
            // A wider run is a filled button (e.g. the purple "All" filter), not a checkbox.
            if CGFloat(h.first - h.last) > 18 * s { return nil }  // boxes measured 10-11, the All button about 34
            let right = CGFloat(h.first + h.last) / 2
            let cx = (right - CGFloat(size) / 2) / s + cap.region.minX
            return Checkbox(state: h.state, center: CGPoint(x: cx, y: CGFloat(rowY) / s + cap.region.minY), fill: h.fill)
        }

        var x = startX - 2
        while CGFloat(startX - x) < maxScan * s {
            var purple = 0, black = 0, total = 0
            for dy in -size / 2..<size / 2 {
                for dx in 0..<size {
                    guard let (r, g, b) = px(x - dx, rowY + dy) else { continue }
                    total += 1
                    if b > 150 && r < 130 && g < 120 { purple += 1 }
                    else if r + g + b < 20 { black += 1 }
                }
            }
            if total > 0 {
                let p = Double(purple) / Double(total), k = Double(black) / Double(total)
                let state: BoxState? = p > 0.45 ? .ticked : (k > 0.6 ? .unticked : nil)
                if let state {
                    let fill = state == .ticked ? p : k
                    if let h = hit { hit = (h.state, h.first, x, max(h.fill, fill)) }
                    else { hit = (state, x, x, fill) }
                } else if let h = hit {
                    return result(h)
                }
            }
            x -= max(1, Int(s))
        }
        return hit.flatMap(result)
    }
}


extension Checkboxes {
    /// Read the state at a known checkbox position (used to verify a click). A ticked row can be
    /// highlighted in the same purple as the box, which makes the scan in `find` reject it as too wide,
    /// so verification samples the box itself instead.
    static func state(_ cap: Capture, at center: CGPoint) -> BoxState? {
        guard let data = cap.image.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else { return nil }
        let bpr = cap.image.bytesPerRow, bpp = cap.image.bitsPerPixel / 8
        let little = cap.image.bitmapInfo.contains(.byteOrder32Little)
        let alphaFirst = [.first, .premultipliedFirst, .noneSkipFirst].contains(cap.image.alphaInfo)
        let s = cap.scale
        let cx = Int(((center.x - cap.region.minX) * s).rounded()), cy = Int(((center.y - cap.region.minY) * s).rounded())
        let half = Int((5 * s).rounded())
        var purple = 0, black = 0, white = 0, total = 0
        for y in (cy - half)...(cy + half) {
            for x in (cx - half)...(cx + half) {
                guard x >= 0, y >= 0, x < cap.image.width, y < cap.image.height else { continue }
                let o = y * bpr + x * bpp
                let c0 = Int(ptr[o]), c1 = Int(ptr[o + 1]), c2 = Int(ptr[o + 2]), c3 = Int(ptr[o + 3])
                let (r, g, b) = little ? (c2, c1, c0) : (alphaFirst ? (c1, c2, c3) : (c0, c1, c2))
                total += 1
                if b > 150 && r < 130 && g < 120 { purple += 1 }
                else if r + g + b < 20 { black += 1 }
                else if r + g + b > 600 { white += 1 }
            }
        }
        guard total > 0 else { return nil }
        let p = Double(purple) / Double(total), k = Double(black) / Double(total), w = Double(white) / Double(total)
        if k > 0.5 { return .unticked }
        if p + w > 0.6 && p > 0.3 { return .ticked }  // purple box with a white tick
        return nil
    }
}

// MARK: - Small light glyph (e.g. a tab's close mark) inside a region

enum Glyph {
    /// Centre of the light pixels inside `zone` (global points), or nil if there are too few or too many
    /// to be a small glyph. Tuned for Service Studio's dark theme.
    static func lightCluster(_ cap: Capture, in zone: CGRect) -> CGPoint? {
        guard let data = cap.image.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else { return nil }
        let bpr = cap.image.bytesPerRow, bpp = cap.image.bitsPerPixel / 8
        let little = cap.image.bitmapInfo.contains(.byteOrder32Little)
        let alphaFirst = [.first, .premultipliedFirst, .noneSkipFirst].contains(cap.image.alphaInfo)
        let s = cap.scale
        let r = zone.intersection(cap.region)
        guard !r.isNull, r.width > 1, r.height > 1 else { return nil }
        let x0 = Int(((r.minX - cap.region.minX) * s).rounded()), x1 = Int(((r.maxX - cap.region.minX) * s).rounded())
        let y0 = Int(((r.minY - cap.region.minY) * s).rounded()), y1 = Int(((r.maxY - cap.region.minY) * s).rounded())
        var sx = 0, sy = 0, n = 0, total = 0
        for y in max(0, y0)..<min(cap.image.height, y1) {
            for x in max(0, x0)..<min(cap.image.width, x1) {
                let o = y * bpr + x * bpp
                let c0 = Int(ptr[o]), c1 = Int(ptr[o + 1]), c2 = Int(ptr[o + 2]), c3 = Int(ptr[o + 3])
                let (rr, gg, bb) = little ? (c2, c1, c0) : (alphaFirst ? (c1, c2, c3) : (c0, c1, c2))
                total += 1
                if rr + gg + bb > 330 { sx += x; sy += y; n += 1 }
            }
        }
        guard n >= Int(4 * s * s), total > 0, Double(n) / Double(total) < 0.35 else { return nil }
        return CGPoint(x: CGFloat(sx) / CGFloat(n) / s + cap.region.minX, y: CGFloat(sy) / CGFloat(n) / s + cap.region.minY)
    }
}
